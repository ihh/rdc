// Prolog syntax highlighting for the model editor: source text -> HTML spans.
// Words with a meaning in rdc (the reaction language, the tools and the game
// layer) get their own class.
const RESERVED = new Set(`r cell species color init clock time world include rate
  time_basis basis direction num_dirs is_next_dir is_opposite offset tally
  palette tool tool_radius tool_rate overwrites supply icon
  key idle swap remove gain all_gain key_code key_latch begin happen paint world_size
  write read place remove_cursor respawn press release store recall restart terminal locate removed cursor_at self measure count_type say pause finish spray
  character spawn agents spectators remove_cursor_if_unresponsive may_be_unresponsive drive reward
  meter show view transparent sight remember`.split(/\s+/));
const TOKENS = [
  ['comment', /%[^\n]*|\/\*[\s\S]*?(\*\/|$)/y],
  ['string', /'(?:[^'\\\n]|\\.|'')*'?|"(?:[^"\\\n]|\\.)*"?/y],
  ['number', /0'.|\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/y],
  ['var', /[A-Z_][A-Za-z0-9_]*/y],
  ['atom', /[a-z][A-Za-z0-9_]*/y],
  ['op', /:-|-->|->|\\\+|=\.\.|\\==|=:=|=\\=|[=\\<>@]+|\bis\b|[+\-*\/^;|!]/y],
];
const esc = s => s.replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]));
export function highlight(src) {
  let out = '', i = 0;
  while (i < src.length) {
    let matched = false;
    for (const [cls, re] of TOKENS) {
      re.lastIndex = i;
      const m = re.exec(src);
      if (!m || !m[0]) continue;
      let c = cls;
      if (cls === 'atom') {
        if (RESERVED.has(m[0])) c = 'kw';
        else if (src[i + m[0].length] === '(') c = 'functor';
      }
      out += `<span class="pl-${c}">${esc(m[0])}</span>`;
      i += m[0].length; matched = true; break;
    }
    if (!matched) { out += esc(src[i]); i++; }
  }
  return out + '\n';                      // a trailing newline keeps the last line's height
}
// The source line a compiler message points at, or null.
export function errorLine(msg) {
  const pats = [/\.pl:(\d+):\d+:/, /line\((\d+)/, /clause\(\d+,\s*(\d+)/, /\bline (\d+)/];
  for (const p of pats) { const m = p.exec(msg); if (m && +m[1] > 0) return +m[1]; }
  return null;
}
