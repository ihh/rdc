// rdc in the browser: the Prolog compiler itself, unchanged, on the WebAssembly
// build of SWI-Prolog. Used by rdc-worker.js and by tests/test_web_compiler.mjs.
(function (root) {
  const OUT = '/out';
  const COMPILE = `
    catch(( atom_string(F, File), atom_string(W, World),
            ( W == '' -> Opts = [] ; Opts = [world(W)] ),
            user:compile(F, '/out', Opts), R = "ok", D = "" ),
          E,
          ( E = rd(K, Detail)
          -> format(string(D), "~w: ~W", [K, Detail, [quoted(true), max_depth(12)]]), R = "rejected"
          ;  message_to_codes_safe(E, D), R = "error" ))`;
  const HELPER = `
    message_to_codes_safe(E, S) :-
        catch(( '$messages':translate_message(E, L, []),
                with_output_to(string(S), print_message_lines(current_output, '', L)) ),
              _, format(string(S), "~q", [E])).`;

  async function create({ SWIPL, locateFile, sources }) {
    let log = [];
    const swipl = await SWIPL({ arguments: ['-q'], locateFile, print: x => log.push(x), printErr: x => log.push(x) });
    const FS = swipl.FS, write = (path, text) => {
      FS.mkdirTree(path.slice(0, path.lastIndexOf('/')));
      FS.writeFile(path, text);
    };
    for (const [path, text] of Object.entries(sources)) write('/rdc/' + path, text);
    write('/rdc/web_helper.pl', HELPER);
    swipl.prolog.query("asserta(user:file_search_path(library, '/rdc/viewer/compiler/extra'))").once();
    const loaded = swipl.prolog.query("working_directory(_, '/rdc'), consult('/rdc/rdc.pl'), consult('/rdc/web_helper.pl')").once();
    if (!loaded.success) throw new Error('could not load rdc: ' + log.slice(-5).join('\n'));

    // Compile `text` as the file at `path` (relative to the project, so its
    // include/1 paths resolve). world: a world name, or '' for the model's own.
    function compile(path, text, world = '') {
      if (!/^[a-z0-9_]*$/.test(world)) throw new RangeError('bad world name');
      log = [];
      if (text !== undefined) write('/rdc/' + path, text);
      const t0 = Date.now();
      const r = swipl.prolog.query(COMPILE, { File: path, World: world }).once();
      const seconds = (Date.now() - t0) / 1000;
      if (!r.success || r.R === undefined) return { status: 'error', detail: 'compiler failed\n' + log.join('\n'), seconds, log };
      const status = String(r.R);
      if (status !== 'ok') return { status, detail: String(r.D), seconds, log };
      const wasm = FS.readFile(OUT + '/model.wasm');
      const json = FS.readFile(OUT + '/model.json', { encoding: 'utf8' });
      return { status, wasm: wasm.slice(), json, seconds, log };
    }
    // A query against the model the last compile loaded (lib/rd_repl.pl).
    function query(text) {
      const r = swipl.prolog.query(`( nb_current(rd_last_model, M) -> rd_repl:repl_text(M, T, S) ; S = "error: compile a model first" )`, { T: text }).once();
      return r.success ? String(r.S) : 'error: ' + log.slice(-3).join(' ');
    }
    return { compile, query };
  }
  const api = { create };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.RdcCompiler = api;
})(typeof self !== 'undefined' ? self : this);
