// Native outputs, portable helper commands and state-only delivery to a temporary socket.
const {run}=require('../Resources/ProjectConfiguration/bridge.cjs')
const fs=require('node:fs'), path=require('node:path'), net=require('node:net')
const assert=require('node:assert/strict')
const {spawnSync}=require('node:child_process')
const tools=path.resolve(__dirname,'../.build/config-tools')
const helper=path.resolve(__dirname,'../build/FS Terminal.app/Contents/Resources/bin/lmux-hook')
const session=fs.mkdtempSync('/tmp/fs-activity-')
const socket=session+'/hooks.sock'
const env={PATH:'/usr/bin:/bin',LMUX_PANE_ID:'test',LMUX_PANE_NONCE:'nonce',LMUX_SOCKET:socket,FSTERM_HOOK:helper}
const sample=JSON.stringify({prompt:'PRIVATE-TEST',notification_type:'ToolPermission'})
const received=[]
const server=net.createServer(client=>{
  let input=''
  client.on('data',chunk=>input+=chunk)
  client.on('end',()=>received.push(JSON.parse(input)))
})
function exercise(command,outer=env) {
  const proc=spawnSync('/bin/sh',['-c',command],{env:outer,input:sample,timeout:2000})
  assert.equal(proc.status,0)
  assert.equal(proc.stdout.length,0)
  assert.equal(proc.stderr.length,0)
}
async function check() {
  const observers=['geminicli','opencode','antigravity-cli','qwencode','copilotcli','cursor']
  const project=session+'/Nuboo'
  fs.mkdirSync(project)
  const base={project,state:session+'/state',targets:observers,tools,items:[],observers}
  function sync(q) {
    const r=run({...q,action:'preview'})
    assert(r.token)
    run({...q,action:'preview',confirm:r.token})
  }
  sync(base)
  const status=run({...base,action:'scan'})
  for(const id of observers) {
    const files=status.agents.find(a=>a.id===id).files
    assert(files.some(f=>fs.readFileSync(path.join(project,f),'utf8').includes('FSTERM_HOOK')),id)
  }
  const gem=JSON.parse(fs.readFileSync(project+'/.gemini/settings.json')).hooks
  const get=e=>gem[e][0].hooks[0].command
  exercise(get('BeforeAgent'),{PATH:env.PATH})
  for(const name of ['SessionStart','BeforeAgent','Notification','AfterTool','AfterAgent','SessionEnd']) exercise(get(name))
  const mini=require('../Resources/ProjectConfiguration/minimax.json')
  exercise(mini.hooks.PermissionRequest[0].hooks[0].args[1])
  const kimi=require('node:module').createRequire(tools+'/package.json')('smol-toml')
  exercise(kimi.parse(fs.readFileSync(__dirname+'/../Resources/ProjectConfiguration/kimi.toml','utf8')).hooks.find(h=>h.event==='Stop').command)
  await new Promise(r=>setTimeout(r,150))
  assert.deepEqual(received.map(r=>r.hook.notification_type),['idle','working','blocked','working','done','clear','blocked','done'])
  assert.deepEqual(received.slice(-2).map(r=>r.hook.agent_type),['mcode','kimi'])
  assert(!JSON.stringify(received).includes('PRIVATE-TEST'))
  const imported=run({...base,action:'import',from:['geminicli']})
  assert(!JSON.stringify(imported.items).includes('FSTERM_HOOK'))
  sync({...base,observers:[]})
  assert(!fs.existsSync(project+'/.gemini/settings.json'))
  console.log('PASS six native outputs, observer removal, Gemini, MiniMax and Kimi socket delivery without prompt payloads')
}
server.listen(socket,()=>check().catch(e=>{console.error(e);process.exitCode=1}).finally(()=>{
  server.close()
  fs.rmSync(session,{force:true,recursive:true})
}))
