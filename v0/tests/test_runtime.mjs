import assert from 'node:assert/strict';
import {CompiledReactions} from '../runtime/residual.mjs';
const a=v=>({k:'atom',v}),v=id=>({k:'var',id}),t=(f,...args)=>({k:'term',f,args});

const voter={format:'ca-residual-v0',lambda:.5,tables:{},rules:[
 {a:a('zero'),b:a('one'),c:a('zero'),d:a('zero'),rate:.25,guards:[]},
 {a:a('one'),b:a('zero'),c:a('one'),d:a('one'),rate:.25,guards:[]}
]};
const vm=new CompiledReactions(voter);
assert.deepEqual(vm.sample('zero','one',0.1),['zero','zero']);
assert.deepEqual(vm.sample('zero','one',0.75),['zero','one']);
assert.deepEqual(vm.sample('one','zero',0.1),['one','one']);
assert.deepEqual(vm.sample('zero','zero',0.1),['zero','zero']);

const factored={format:'ca-residual-v0',lambda:.3,tables:{'output/2':[
 ['red','red'],['red','blue'],['blue','red']]},rules:[
 {a:t('cell',v(0)),b:t('cell',v(1)),c:t('cell',v(2)),d:t('cell',v(1)),rate:.1,
  guards:[{mode:'table',pred:'output/2',args:[v(0),v(2)]}]}
]};
const fm=new CompiledReactions(factored);
const red={f:'cell',args:['red']},blue={f:'cell',args:['blue']};
const outcomes=fm.reactions(red,blue);
assert.deepEqual(outcomes,[{c:blue,d:blue,rate:.1}]);
assert.deepEqual(fm.sample(red,blue,0.1),[blue,blue]);
assert.deepEqual(fm.sample(red,blue,0.75),[red,blue]);
assert.equal(fm.bindA(red).length,1);
console.log('JavaScript residual runtime tests: 8 assertions passed.');
