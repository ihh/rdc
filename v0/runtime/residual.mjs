/** Reference evaluator for ca-residual-v0. This is JavaScript, not the WASM backend.
 * Finite tables, no recursive predicates and no user-authored code execution.
 * Rules are compiled by compiler/compile.pl, not by this module.
 */
import fs from 'node:fs';

const equal = (a,b) => JSON.stringify(a) === JSON.stringify(b);
const nodeValue = n => n.k === 'atom' ? n.v : n.k === 'num' ? n.v : {f:n.f,args:n.args.map(nodeValue)};

function unify(n,v,env) {
  if(n.k==='var') {
    if(env.has(n.id)) return equal(env.get(n.id),v);
    env.set(n.id,v);return true;
  }
  if(n.k==='num'||n.k==='atom')return equal(n.v,v);
  if(typeof v!=='object'||v===null||v.f!==n.f||!Array.isArray(v.args)||v.args.length!==n.args.length)return false;
  for(let j=0;j<n.args.length;j++)if(!unify(n.args[j],v.args[j],env))return false;
  return true;
}
function resolve(n,env) {
  if(n.k==='var') {if(!env.has(n.id))throw Error(`Unbound variable ${n.id} in compiled rule`);return env.get(n.id);}
  return nodeValue(n.k==='term'?{...n,args:n.args}:n);
}
function construct(n,env) {
  if(n.k==='var')return resolve(n,env);
  if(n.k==='num'||n.k==='atom')return n.v;
  return {f:n.f,args:n.args.map(v=>construct(v,env))};
}
function applyBuiltin(g,env) {
  const [p,q]=g.args, op=g.pred.split('/')[0];
  if(op==='eq'){
    // Rule safety guarantees at least one side has a bound value.
    try {const v=construct(p,env);return unify(q,v,env);}
    catch {return unify(p,construct(q,env),env);}
  }
  const x=construct(p,env),y=construct(q,env);
  if(op==='neq')return !equal(x,y);
  if(typeof x!=='number'||typeof y!=='number')throw Error('Numeric comparison requires numbers');
  return op==='lt'?x<y:op==='le'?x<=y:op==='gt'?x>y:op==='ge'?x>=y: false;
}
function* solveGuards(guards,tables,k,env) {
  if(k===guards.length){yield env;return;}
  const g=guards[k];
  if(g.mode==='builtin'){
    const e=new Map(env);if(applyBuiltin(g,e))yield* solveGuards(guards,tables,k+1,e);
  }else{
    for(const row of tables[g.pred]||[]){
      const e=new Map(env);let okay=true;
      for(let j=0;j<g.args.length;j++)if(!unify(g.args[j],row[j],e)){okay=false;break;}
      if(okay)yield* solveGuards(guards,tables,k+1,e);
    }
  }
}

export class CompiledReactions {
  constructor(ir){
    if(ir.format!=='ca-residual-v0')throw Error('Unsupported IR version');
    if(!(ir.lambda>=0)||!Number.isFinite(ir.lambda))throw Error('Invalid uniformization bound');
    this.ir=ir;this.cache=new Map();this.maxCache=512;
  }
  // Conceptual A currying: source clauses are indexed once per encountered A.
  // No enumeration of possible A/B pairs; specialization is on-demand.
  bindA(a){
    const key=JSON.stringify(a);const cached=this.cache.get(key);if(cached)return cached;
    const residual=[];
    for(const r of this.ir.rules){const env=new Map();if(unify(r.a,a,env))residual.push({r,env});}
    if(this.cache.size>=this.maxCache)this.cache.clear();
    this.cache.set(key,residual);return residual;
  }
  reactions(a,b){
    const out=[];
    for(const {r,env:sourceEnv} of this.bindA(a)){
      const e=new Map(sourceEnv);if(!unify(r.b,b,e))continue;
      for(const answer of solveGuards(r.guards,this.ir.tables,0,e)){
        const c=construct(r.c,answer),d=construct(r.d,answer);
        if(!equal(c,a)||!equal(d,b))out.push({c,d,rate:r.rate});
      }
    }
    return out;
  }
  sample(a,b,p){
    if(!(p>=0&&p<1))throw RangeError('p must be in [0,1)');
    let threshold=p*this.ir.lambda;
    for(const t of this.reactions(a,b)){
      threshold-=t.rate;
      if(threshold<0)return[t.c,t.d];
    }
    return[a,b];
  }
}

export const readCompiled=file=>new CompiledReactions(JSON.parse(fs.readFileSync(file,'utf8')));
