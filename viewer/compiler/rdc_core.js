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

  // onProgress({stage, done, total}): called as the compiler reports its
  // stages (lib/rd_load.pl rd_progress), while it runs.
  async function create({ SWIPL, locateFile, sources, onProgress, stages }) {
    let log = [];
    const out = x => {
      const m = onProgress && /^%%rdc-progress (\S+) (\d+) (\d+)/.exec(x);
      if (m) onProgress({ stage: m[1], done: +m[2], total: +m[3] }); else log.push(x);
    };
    const swipl = await SWIPL({ arguments: ['-q'], locateFile, print: out, printErr: out });
    const FS = swipl.FS, write = (path, text) => {
      FS.mkdirTree(path.slice(0, path.lastIndexOf('/')));
      FS.writeFile(path, text);
    };
    for (const [path, text] of Object.entries(sources)) write('/rdc/' + path, text);
    write('/rdc/web_helper.pl', HELPER);
    swipl.prolog.query("asserta(user:file_search_path(library, '/rdc/viewer/compiler/extra'))").once();
    const loaded = swipl.prolog.query("working_directory(_, '/rdc'), consult('/rdc/rdc.pl'), consult('/rdc/web_helper.pl')").once();
    if (!loaded.success) throw new Error('could not load rdc: ' + log.slice(-5).join('\n'));
    // The global stack is resized to fit what a garbage collection leaves
    // (factor 1) rather than three times it, the default. WebAssembly
    // memory never shrinks, and a stack grows by copying into a new block,
    // so each growth leaves its old block behind as a hole: the memory a
    // compile takes is near the sum of the sizes its stack passes through.
    // On Pipeline with hit points this halves the peak (1,006 to 624 MB
    // under Node) at no cost in time.
    swipl.prolog.query('set_prolog_stack(global, factor(1))').once();
    if (onProgress) swipl.prolog.query('nb_setval(rd_progress, true)').once();
    // stages: CPU time and memory per stage in the log (lib/rd_load.pl rd_stage)
    if (stages) swipl.prolog.query("setenv('RDC_STAGES', 1)").once();

    // Compile `text` as the file at `path` (relative to the project, so its
    // include/1 paths resolve). world: a world name, or '' for the model's own.
    function compile(path, text, world = '') {
      if (!/^[a-z0-9_]*$/.test(world)) throw new RangeError('bad world name');
      log = [];
      if (text !== undefined) write('/rdc/' + path, text);
      if (FS.analyzePath(OUT + '/agent.json').exists) FS.unlink(OUT + '/agent.json');
      const t0 = Date.now();
      const r = swipl.prolog.query(COMPILE, { File: path, World: world }).once();
      const seconds = (Date.now() - t0) / 1000;
      if (!r.success || r.R === undefined) return { status: 'error', detail: 'compiler failed\n' + log.join('\n'), seconds, log };
      const status = String(r.R);
      if (status !== 'ok') return { status, detail: String(r.D), seconds, log };
      const wasm = FS.readFile(OUT + '/model.wasm');
      const json = FS.readFile(OUT + '/model.json', { encoding: 'utf8' });
      // agent.json: written for a trainer file (policy_value/2, learn/2)
      const agent = FS.analyzePath(OUT + '/agent.json').exists ? FS.readFile(OUT + '/agent.json', { encoding: 'utf8' }) : null;
      return { status, wasm: wasm.slice(), json, agent, seconds, log };
    }
    // A query against the model the last compile loaded (lib/rd_repl.pl).
    function query(text) {
      const r = swipl.prolog.query(`( nb_current(rd_last_model, M) -> rd_repl:repl_text(M, T, S) ; S = "error: compile a model first" )`, { T: text }).once();
      return r.success ? String(r.S) : 'error: ' + log.slice(-3).join(' ');
    }
    // Play: load a model's triggers (lib/rd_play.pl) and run them. The game
    // sets the board functions on globalThis first (runtime/rd_game.mjs).
    // library(wasm) reaches JavaScript through `window`; under node, where
    // there is none, globalThis stands in.
    if (typeof window === 'undefined') globalThis.window = globalThis;
    function playLoad(path, text) {
      log = [];
      if (text !== undefined) write('/rdc/' + path, text);
      const r = swipl.prolog.query('catch((atom_string(F, P), rd_play:play_load(F, C), C = _{begin: B, happen: H}), E, (print_message(error, E), fail))', { P: path }).once();
      if (!r.success) throw new Error('could not load the model for play\n' + log.slice(-5).join('\n'));
      return (play.counts = { begin: r.B, happen: r.H });
    }
    function playSeed(seed) { swipl.prolog.query('rd_play:play_seed(S)', { S: seed }).once(); }
    // a script for terminal `self` (-1: the world)
    function playRun(kind, i, self = -1) {
      const r = swipl.prolog.query('rd_play:play_run(K, I, S, J)', { K: kind, I: i, S: self }).once();
      if (!r.success) throw new Error(`${kind} ${i} failed: ` + log.slice(-3).join(' '));
      const out = JSON.parse(String(r.J));
      if (!Array.isArray(out)) throw new Error(`${kind} ${i}: ${out.error}`);
      return out;
    }
    function playPaint(tool, x, y, self = -1) {
      const r = swipl.prolog.query('rd_play:play_paint(T, X, Y, S, J)', { T: tool, X: x, Y: y, S: self }).once();
      if (!r.success) throw new Error('paint failed: ' + log.slice(-3).join(' '));
      const out = JSON.parse(String(r.J));
      if (!Array.isArray(out)) throw new Error('paint: ' + out.error);
      return out;
    }
    function playSpawns(name, self = -1) {
      const r = swipl.prolog.query('rd_play:play_spawns(N, S, J)', { N: name, S: self }).once();
      if (!r.success) throw new Error('spawns failed: ' + log.slice(-3).join(' '));
      const out = JSON.parse(String(r.J));
      if (!Array.isArray(out)) throw new Error('spawns: ' + out.error);
      return out;
    }
    const play = { load: playLoad, seed: playSeed, run: playRun, paint: playPaint, spawns: playSpawns, counts: { begin: 0, happen: 0 } };
    // The compile cache (lib/rd_cache.pl) lives in this instance's memory
    // from one compile to the next. To keep it across instances (the viewer
    // saves it in IndexedDB), useCacheFile(bytes) restores a saved cache, or
    // starts one (bytes null), before the first compile, and cacheFile()
    // gives the cache as the last compile left it.
    const CACHE = '/cache/rdc-cache';
    function useCacheFile(bytes) {
      if (bytes) write(CACHE, bytes); else FS.mkdirTree('/cache');
      swipl.prolog.query(`nb_setval(rd_cache_file, '${CACHE}')`).once();
    }
    function cacheFile() { return FS.analyzePath(CACHE).exists ? FS.readFile(CACHE) : null; }
    return { compile, query, play, useCacheFile, cacheFile };
  }
  const api = { create };
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
  else root.RdcCompiler = api;
})(typeof self !== 'undefined' ? self : this);
