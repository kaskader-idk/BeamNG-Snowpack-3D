// Run with Node.js in workspace root, no dependencies.
const source = require("node:fs").readFileSync("src/ui/ui-vue/mods/snowpack3d/index.js","utf8")
function runTest(source){
  const assert = (flag,label)=>{ if(!flag) throw new Error('Failed '+label) }
  const clock = new Set(), panels = [], messages = [], callbacks = [], connected = new Set()
  const check=()=>{ for(const callback of clock) callback() }
  const tick=(v)=>callbacks.shift()(v)
  class Node {
    constructor(type,txt){
      this.type=type; this.attrs={};this.textContent=txt; this.classList=new Set()
      this.events={}; this.nodes=[]; this.style={};
    }
    get isConnected(){return connected.has(this)}
    get valueAsNumber(){return Number(this.value)}
    append(...nodes){ this.nodes.push(...nodes) }
    getAttributeNames(){return Object.keys(this.attrs)}
    setAttribute(k,v){this.attrs[k]=v}
    cloneNode(){ const e=new Node(this.type);e.attrs={...this.attrs};return e}
    addEventListener(ev,cb){this.events[ev]=cb}
    after(node){connected.add(node)}
    closest(sel){assert(sel==='.sw-row','select parent');return anchor}
    remove(){connected.delete(this)}
  }
  const anchor=new Node('div'), label=new Node('span','On the ground i'), other=new Node('span','Snowfall i')
  label.attrs['data-v-xx']=''
  const panel={querySelectorAll:sel=>[other,label]}, doc={getElementsByClassName:sel=>panels,createElement:type=>new Node(type)}
  const useBridge=()=>({api:{engineLua(txt,cb){messages.push(txt);callbacks.push(cb)}}})
  const lib = Function('document','useBridge','setInterval','clearInterval', source.replace(/^import .*/m,'').replace(/^export /gm,'')+'\nreturn {onLoad,onUnload}')(
    doc,useBridge,callback=>{clock.add(callback);return callback},callback=>clock.delete(callback))
  lib.onLoad();check();assert(!messages.length,'no menu no GE calls')
  panels.push(panel);check()
  assert(connected.size===5,'five rows')
  const row=[...connected][0], [caption,slider]=row.nodes
  assert(caption.nodes[0].attrs['data-v-xx']==='','scoped label')
  assert(slider.min==='0'&&slider.max==='100'&&slider.step==='1'&&slider.type==='range','range')
  assert(slider.disabled,'wait before init')
  const options={depth:0,current:0,ploughed:false,growth:false,ai:false,rate:30}
  tick(options);assert(!slider.disabled&&slider.valueAsNumber===0,'0 accepted')
  check();tick(15);assert(slider.valueAsNumber===15,'changed parent')
  check()
  for(let i=16;i<=100;i++){slider.value=String(i);slider.events.input();check()}
  assert(callbacks.length===1,'no writes during drag')
  slider.events.change();assert(callbacks.length===2,'1 write on release')
  tick(15);assert(slider.valueAsNumber===100,'ignore stale read after edit')
  assert(messages[messages.length-1]==='snowpackLayer and snowpackLayer.setSnowDepth(100)','100 cm set')
  tick(100);assert(caption.nodes[0].textContent==='100 cm','label')
  const [plough,ai,growth,rate]=[...connected].slice(1).map(x=>x.nodes[1])
  assert(rate.disabled && rate.value==="30","hidden rate")
  for (const [k,e] of [["ploughed",plough],["ai",ai],["growth",growth]]){
    e.checked=true
    e.events.change()
    assert(messages.at(-1).includes('setOption("'+k+'",true)'),"toggle "+k)
    options[k]=true
    tick({...options,depth:100,current:102})
  }
  assert(!rate.disabled && caption.nodes[0].textContent.includes('102 cm'),"live depth")
  rate.value="42"
  rate.events.input()
  rate.events.change()
  assert(messages.at(-1).endsWith('setOption("rate",42)'),"rate release")
  tick({...options,depth:100,rate:42})
  row.remove();panels.pop();check()
  panels.push(panel);check();tick(100)
  assert(connected.size===5&&[...connected][0].nodes[1].valueAsNumber===100,'remount')
  lib.onLoad();assert(connected.size===5&&clock.size===1,'reload')
  lib.onUnload();tick(50)
  assert(!connected.size&&!clock.size,'cleanup')
  return 'PASS absent panel, range 0..100, presets, scoped CSS, stale callback, one write/85 edits, remount, reload, unload'
}
console.log(runTest(source))
