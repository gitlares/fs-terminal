const assert=require('node:assert/strict'),fs=require('node:fs'),os=require('node:os'),{join,resolve}=require('node:path')
const {run,targets}=require('../Resources/ProjectConfiguration/bridge.cjs')
const base=fs.mkdtempSync(join(os.tmpdir(),'fs-config-'))
const tools=resolve(__dirname,'../.build/config-tools')
const project=join(base,'Nuboo'),other=join(base,'Other')
const agents=['claudecode','codexcli','geminicli']
const request={tools,project,state:join(base,'private'),targets:agents}
const call=(action,extra={})=>run({...request,action,...extra})
const put=(name,value)=>{const p=join(project,name);fs.mkdirSync(require('node:path').dirname(p),{recursive:true});fs.writeFileSync(p,value)}
const get=p=>fs.readFileSync(join(project,p),'utf8')
const apply=(extra={},action='preview')=>{
  const before=call(action,extra)
  if(before.warnings.length) console.log(before.warnings)
  if(before.token) assert(call(action,{...extra,confirm:before.token,revision:before.revision}).applied)
  return before
}
try {
  fs.mkdirSync(other)
  put('CLAUDE.md','Review contracts before publishing.\n')
  put('.mcp.json','{"mcpServers":{"fsterm":{"command":"fsterm","args":["mcp"]}}}\n')
  put('.codex/config.toml','[mcp_servers.fsterm]\ncommand = "fsterm"\nargs = ["mcp"]\n')
  put('.gemini/settings.json','{"general":{"vimMode":true}}')
  put('.claude/settings.json',JSON.stringify({hooks:{Stop:[{hooks:[{type:'command',command:'true # lmux-managed'}]}]}}))
  const imported=call('import',{from:['claudecode']})
  assert(imported.items.some(i=>i.kind==='rules'))
  assert(!JSON.stringify(imported.items).includes('# lmux-managed'))
  assert(imported.items.some(i=>i.name==='fsterm'))
  assert(!fs.existsSync(join(project,'.rulesync')))
  const folder=join(base,'audit-notes')
  fs.mkdirSync(join(folder,'scripts'),{recursive:true})
  fs.writeFileSync(join(folder,'scripts/check.sh'),'#!/bin/sh\ntrue\n',{mode:0o755})
  const skill='---\nname: audit-notes\ndescription: Review project notes\n---\nRead the project notes on request.\n'
  fs.writeFileSync(join(folder,'SKILL.md'),skill)
  assert(!call('skill',{file:join(folder,'SKILL.md')}).items[0].folder)
  assert.equal(call('skill',{file:folder}).items[0].folder,folder)
  const item=(kind,name,text)=>({kind,name,text,targets:agents})
  const items=[{...imported.items.find(i=>i.kind==='rules'),targets:agents},
    {...item('skills','audit-notes',skill),folder},
    item('permissions','permissions','{"permission":{"bash":{"git push":"deny"}}}'),
    item('hooks','hooks','{"version":1,"hooks":{"postToolUse":[{"matcher":"Write","command":"true"}]}}'),
    item('mcp','local-notes','{"command":"echo","type":"stdio","args":["notes"]}'),
    item('mcp','reference','{"type":"http","url":"http://localhost:31337/mcp"}')]
  const preview=call('preview',{items})
  assert(!fs.existsSync(join(project,'.rulesync')))
  assert.throws(()=>call('preview',{items,confirm:'bad'}),/expired/)
  apply({items})
  console.log('Nuboo',project)
  for(const f of ['CLAUDE.md','AGENTS.md','GEMINI.md']) assert.match(get(f),/Review contracts/)
  for(const f of ['.agents','.claude','.gemini']) assert.match(get(f+'/skills/audit-notes/scripts/check.sh'),/true/)
  assert.match(get('.codex/config.toml'),/fsterm/)
  assert.match(get('.mcp.json'),/fsterm/)
  assert.match(get('.gemini/settings.json'),/vimMode/)
  assert.match(get('.codex/rules/rulesync.rules'),/forbidden/)
  assert.match(get('.gemini/policies/rulesync.toml'),/deny/)
  assert.match(get('.claude/settings.json'),/deny/)
  assert.equal(get('.claude/settings.json').split('# lmux-managed').length,2)
  const scan=call('scan')
  assert.equal(scan.changed,false)
  assert.equal(call('preview',scan).changes.length,0)
  assert(!scan.agents.some(a=>a.drift.length))
  if(process.env.FS_KEEP_FIXTURE) fs.cpSync(base,process.env.FS_KEEP_FIXTURE,{recursive:true,errorOnExist:true,force:false})
  const changed=scan.items.map(i=>i.kind==='skills'?{...i,targets:['claudecode']}:i)
  apply({items:changed})
  assert(!fs.existsSync(join(project,'.agents/skills/audit-notes/SKILL.md')))
  assert(fs.existsSync(join(project,'.claude/skills/audit-notes/SKILL.md')))
  apply({},'restore')
  assert.match(get('.agents/skills/audit-notes/SKILL.md'),/Review/)
  put('AGENTS.md','Custom change')
  assert(call('scan').agents.find(a=>a.id==='codexcli').drift.includes('AGENTS.md'))
  assert.throws(()=>call('preview',{revision:scan.revision,items:scan.items}),/changed/)
  assert.throws(()=>call('preview',{items:[item('mcp','bad','{"command":"echo","env":{"TOKEN":"plain"}}')]}),/references/)
  apply({project:other,items:[item('rules','other','---\nroot: true\n---\nOther project\n')]})
  assert.match(fs.readFileSync(join(other,'AGENTS.md'),'utf8'),/Other project/)
  assert.equal(get('AGENTS.md'),'Custom change')
  fs.symlinkSync(other,join(project,'.cursor'))
  assert.throws(()=>call('scan'),/link/)
  console.log('PASS import, preview, credentials, skills, MCP, guardrails, drift, restore, isolation')
} finally { fs.rmSync(base,{recursive:true,force:true}) }
