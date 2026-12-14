// Single-request adapter. Rulesync never runs in a project or with the user's HOME.
'use strict'
const fs = require('node:fs'), path = require('node:path'), os = require('node:os')
const {spawnSync} = require('node:child_process')
const {createHash, randomUUID} = require('node:crypto')
const {isDeepStrictEqual: same} = require('node:util')
const {createRequire} = require('node:module')
const {join, dirname, basename} = path
const hash = data => createHash('sha256').update(data).digest('hex')
const json = value => JSON.stringify(value, null, 2) + '\n'
const check = (ok, msg) => { if (!ok) throw Error(msg) }
const exists = f => fs.existsSync(f)
const read = f => fs.readFileSync(f, 'utf8')
const mkdir = p => fs.mkdirSync(p, {recursive:true,mode:0o700})
const privateWrite = (p,data,mode=0o600) => {
  mkdir(dirname(p))
  const tmp = join(dirname(p), '.fs-'+randomUUID())
  try {
    fs.writeFileSync(tmp,data,{flag:'wx',mode})
    fs.chmodSync(tmp,mode)
    fs.renameSync(tmp,p)
  } finally { fs.rmSync(tmp,{force:true}) }
}
const features = ['rules','skills','mcp','hooks','permissions']
const catalog = {
  claudecode:['CLAUDE.md','.claude/rules','.claude/skills','.mcp.json','.claude/settings.json'],
  codexcli:['AGENTS.md','.agents/skills','.codex/config.toml','.codex/hooks.json','.codex/rules/rulesync.rules'],
  geminicli:['GEMINI.md','.gemini/skills','.gemini/memories','.gemini/settings.json','.gemini/policies/rulesync.toml'],
  'antigravity-cli':['AGENTS.md','.agents/skills','.agents/mcp_config.json','.agents/hooks.json','.agents/rules'],
  copilotcli:['.github/copilot-instructions.md','.github/instructions','.github/skills','.github/mcp.json','.github/hooks'],
  cursor:['.cursor/rules','.cursor/skills','.cursor/mcp.json','.cursor/hooks.json','.cursor/cli.json'],
  opencode:['AGENTS.md','.opencode/skills','.opencode/memories','opencode.jsonc','opencode.json','.opencode/plugins/rulesync-hooks.js'],
  qwencode:['QWEN.md','.qwen/skills','.qwen/rules','.qwen/settings.json'],
  'kimi-code':['.kimi-code/AGENTS.md','.kimi-code/skills','.kimi-code/mcp.json','.kimi-code/local.toml']
}
const targets = Object.keys(catalog)
const serverMap = obj => obj.mcpServers ?? obj.mcp_servers ?? obj.mcp?.servers ?? {}
const reserved = name => ['fsterm','fs-terminal'].includes(name.toLowerCase())
const excluded = {'antigravity-cli':['permissions'],copilotcli:['permissions'],'kimi-code':['hooks']}
// Native observer events only. Do not install a second copy of Claude/Codex onboarding hooks.
const reporters = {
  geminicli:'gemini','antigravity-cli':'agy',copilotcli:'copilot',cursor:'cursor-agent',opencode:'opencode',qwencode:'qwen'
}
function addObserver(t,policy) {
  const events={sessionStart:'idle',beforeSubmitPrompt:'working',stop:'done',sessionEnd:'clear'}
  if(t==='antigravity-cli') {
    delete events.beforeSubmitPrompt
    events.preToolUse='working'
  } else if(t!=='cursor') {
    events.postToolUse='working'
    if(t==='geminicli') events.notification='notification'
    else events.permissionRequest='blocked'
  }
  if(t==='opencode' || t==='antigravity-cli') delete events.sessionEnd
  const hooks=policy.hooks??={}
  for(const [event,state] of Object.entries(events)) {
    const command='test -n "$FSTERM_HOOK" && "$FSTERM_HOOK" report '+reporters[t]+' '+state+' || true'
    const list=hooks[event]??=[]
    if(!list.some(h=>h.command===command)) list.push({command})
  }
  return policy
}
const route = '.rulesync/fs-terminal.json'
const safeName = s => typeof s==='string' && /^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$/.test(s) && !['constructor','prototype','__proto__'].includes(s)
const key = i => i.kind+'/'+i.name
const unique = a => [...new Set(a)]
function safe(root, rel) {
  let p = root
  for (const part of rel.split('/')) {
    check(part && part !== '.' && part !== '..' && !/[\0\r\n]/.test(part), 'Invalid path')
    p = join(p,part)
    const st = fs.lstatSync(p,{throwIfNoEntry:false})
    check(!st || st.isFile() || st.isDirectory(), 'Unsupported link or special file: '+rel)
  }
  return p
}
const skippedLinks = new Set()
function files(root, rel, list=[]) {
  const p = safe(root,rel)
  const st = fs.statSync(p,{throwIfNoEntry:false})
  if (!st) return list
  if (st.isDirectory()) {
    check(rel.split('/').length < 24,'Folder too deep')
    for (const child of fs.readdirSync(p).sort()) {
      // A link inside a folder FS Terminal reads (a skill symlinked from elsewhere) is not ours:
      // leave it alone. Writing through a link is still refused by safe().
      if (fs.lstatSync(join(p,child),{throwIfNoEntry:false})?.isSymbolicLink()) { skippedLinks.add(rel+'/'+child); continue }
      files(root,rel+'/'+child,list)
    }
  } else {
    check(st.size<=16*1024*1024 && list.length<3000,'Configuration too large: '+rel)
    list.push(rel)
  }
  return list
}
function record(p) {
  if (!exists(p)) return null
  const st=fs.statSync(p)
  check(st.isFile() && st.size<=16*1024*1024,'Expected a regular configuration file')
  return {bytes:fs.readFileSync(p).toString('base64'),mode:st.mode&0o777}
}
const data = rec => Buffer.from(rec.bytes,'base64')
const textOf = rec => data(rec).toString('utf8')
const digest = rec => rec ? hash(rec.mode+':'+rec.bytes) : '-'
function put(root,rel,rec) {
  const p=safe(root,rel)
  if (!rec) fs.rmSync(p,{force:true})
  else privateWrite(p,data(rec),rec.mode)
}
const entry = (text,mode=0o600) => ({bytes:Buffer.from(text).toString('base64'),mode})
const sensitive = /(?:-----BEGIN [^\n]*PRIVATE KEY|(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-)[\w-]{12,}|(?:Bearer\s+|(?:token|password|secret|api[_-]?key)\s*[:=]\s*["']?)[a-z0-9._+-]{6,})/i
function validateObject(x) {
  if (!x || typeof x !== 'object') return
  for (const [k,v] of Object.entries(x)) {
    check(!['__proto__','constructor','prototype'].includes(k),'Invalid configuration key')
    validateObject(v)
  }
}
function validateServer(obj) {
  check(obj && typeof obj==='object' && !Array.isArray(obj),'Expected MCP object')
  validateObject(obj)
  const type=obj.type || (obj.url?'http':'stdio')
  check(['stdio','http'].includes(type),'Only stdio and HTTP are supported')
  if (type==='stdio') {
    check(typeof obj.command==='string' && obj.command.trim() && !obj.url,'Missing stdio command')
    check(!obj.args || (Array.isArray(obj.args) && obj.args.every(v=>typeof v==='string')),'Arguments must be strings')
  } else {
    const u = new URL(obj.url)
    check(['https:','http:'].includes(u.protocol) && !u.username && !u.password && !u.search && !u.hash && !obj.command,'Use a plain HTTP endpoint without credentials or query parameters')
  }
  const ref = v => typeof v==='string' && /^\$\{[A-Z_][A-Z_0-9]*\}$/.test(v)
  for(const [k,v] of Object.entries(obj)) {
    if (/^(env|headers|http_headers)$/i.test(k)) {
      check(v && typeof v==='object' && !Array.isArray(v) && Object.values(v).every(ref),'Use only environment references such as ${NAME} or native authentication')
    } else if (/auth|token|secret|password|api.?key|credential/i.test(k)) {
      check(k==='bearer_token_env_var' && /^[A-Z_][A-Z_0-9]*$/.test(v),'Use native authentication')
    }
  }
  check(!sensitive.test(json(obj)) && !(obj.args||[]).some(a=>/--?(?:token|api-key|password|secret|authorization)/i.test(a)),'Remove credentials from MCP settings')
}
const sourceRoots=['rules','skills','mcp.jsonc','hooks.jsonc','permissions.jsonc','fs-terminal.json','mcp.json','hooks.json','permissions.json'].map(p=>'.rulesync/'+p)
// Private acceleration index. Directory times also cover additions and removals.
// Only cache a snapshot whose bytes match the synchronized manifest.
function cacheLaunch(root,state,manifest) {
  const expected=Object.assign({},manifest.sources,...Object.values(manifest.inventory))
  const stamps={}
  function visit(rel) {
    const p=safe(root,rel)
    const st=fs.lstatSync(p,{bigint:true,throwIfNoEntry:false})
    stamps[rel]=st?String(st.ctimeNs)+':'+st.ino:''
    if(!st) return
    if(st.isDirectory()) {
      check(rel.split('/').length<24,'Folder too deep')
      for(const f of fs.readdirSync(p)) visit(rel+'/'+f)
    } else {
      check(expected[rel]===digest(record(p)),'Concurrent change')
      delete expected[rel]
    }
  }
  for(const p of unique([...sourceRoots,...Object.values(catalog).flat()])) visit(p)
  check(!Object.keys(expected).length,'Missing files')
  privateWrite(join(state,'launch-v1.json'),JSON.stringify(stamps))
}
function run(q) {
  process.umask(0o077)
  const root=fs.realpathSync(q.project)
  check(root!=='/' && root!==os.homedir() && fs.statSync(root).isDirectory(),'Choose a project directory')
  const state=join(q.state,hash(root)), db=join(state,'manifest.json'), backup=join(state,'backup.json')
  const old=exists(db)?JSON.parse(read(db)):{owned:{},sources:{},inventory:{}}
  const scratch=fs.mkdtempSync(join(os.tmpdir(),'fs-project-'))
  try { return request() } finally { fs.rmSync(scratch,{recursive:true,force:true}) }
  function request() {
    const warnings=[], notices=[], inventory={}, drift={}, sources={}, native={}, generatedViews={}
    const original = rel=>record(safe(root,rel))
    for(const t of targets) {
      const paths=unique([...catalog[t].flatMap(p=>files(root,p)),...Object.keys(old.owned).filter(p=>old.owned[p].agents.includes(t))])
      inventory[t]={}
      for(const p of paths) {
        native[p] ??= original(p)
        if(native[p]) inventory[t][p]=digest(native[p])
      }
      drift[t]=unique([...Object.keys(old.inventory[t]||{}),...Object.keys(inventory[t])]).filter(p=>old.inventory[t]?.[p]!==inventory[t][p])
    }
    for(const p of sourceRoots)
      for(const f of files(root,p)) sources[f]=original(f)
    const hashes = obj=>Object.fromEntries(Object.entries(obj).sort(([a],[b])=>a.localeCompare(b)).map(([p,r])=>[p,digest(r)]))
    const changed=!same(hashes(sources),old.sources)
    const inventoryNames = (id) => Object.keys(inventory[id]).filter(p=>!old.owned[p]?.agents.includes(id))
    const revision=hash(json([hashes(sources),inventory,exists(db)?hash(read(db)):null]))
    for(const l of [...skippedLinks].sort()) notices.push('Linked, not managed • '+l)
    const result={revision,changed,configured:!!sources[route],backup:exists(backup),warnings,notices,agents:targets.map(id=>({
      id,files:Object.keys(inventory[id]),drift:exists(db)?drift[id]:[],unmanaged:inventoryNames(id),missing:excluded[id]||[],issues:old.issues?.[id]||[]
    }))}
    if(q.revision) check(q.revision===revision,'Project changed. Refresh and review the new differences.')
    if(q.action==='status') {
      if(q.launch && !changed && result.configured && !result.agents.some(a=>a.drift.length)) cacheLaunch(root,state,old)
      return result
    }
    const requireTool=createRequire(join(q.tools,'package.json'))
    const yaml=requireTool('js-yaml'), jsonc=requireTool('jsonc-parser'), toml=requireTool('smol-toml')
    const parse=(s,label)=>{
      const errors=[]
      const obj=jsonc.parse(s,errors,{allowTrailingComma:true})
      check(!errors.length && obj && typeof obj==='object' && !Array.isArray(obj),'Invalid JSON: '+label)
      validateObject(obj)
      return obj
    }
    for (const agent of result.agents) {
      agent.servers=[]
      for(const p of agent.files.filter(f=>!f.includes('/skills/') && /[.](jsonc?|toml)$/.test(f))) {
        try {
          const obj=p.endsWith('.toml')?toml.parse(textOf(native[p])):parse(textOf(native[p]),p)
          agent.servers.push(...Object.keys(serverMap(obj)))
        } catch { agent.issues.push('Invalid native file • '+p) }
      }
    }
    function markdown(s) {
      const m=s.match(/^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/)
      check(!/^---[^\s]/.test(s),'Unsupported front matter')
      const meta=m?yaml.load(m[1],{schema:yaml.JSON_SCHEMA}):{}
      check(meta && typeof meta==='object' && !Array.isArray(meta),'Invalid YAML header')
      validateObject(meta)
      return {meta,body:s.slice(m?.[0].length||0)}
    }
    const front=(meta,body)=>'---\n'+yaml.dump(meta,{noRefs:true,lineWidth:-1})+'---\n'+body
    const routing=sources[route]?parse(textOf(sources[route]),route):{agents:[],assignments:{}}
    const items=[]
    const sourcesOf={}
    function decode(tree,from) {
      const out=[]
      for(const [p,r] of Object.entries(tree)) {
        const parts=p.split('/'), kind=parts[1].split('.')[0]
        if(!features.includes(kind)) continue
        function add(name,text,def) {
          check(safeName(name),'Unsupported name: '+name)
          const id=kind+'/'+name
          const assigned=from?[from]:routing.assignments?.[id]??def??['*']
          check(Array.isArray(assigned),'Invalid targets: '+name)
          out.push({name,text,kind,targets:assigned.includes('*')?targets:assigned})
          if(!from) { check(!sourcesOf[id],'Duplicate source: '+id); sourcesOf[id]=p }
        }
        if(kind==='rules' || kind==='skills') {
          if(kind==='skills' && (parts.length!==4 || parts[3]!=='SKILL.md')) continue
          if(kind==='rules' && !p.endsWith('.md')) continue
          const s=textOf(r), {meta}=markdown(s)
          add(kind==='rules'?basename(p,'.md'):parts[2],s,meta.targets)
        } else {
          const obj=parse(textOf(r),p)
          if(kind==='mcp') {
            for(const [name,server] of Object.entries(obj.mcpServers||{})) {
              try {validateServer(server);add(name,json(server),server.targets)}
              catch { if(!from) throw Error('Review MCP '+name+' outside FS Terminal. Only stdio/HTTP and references are allowed.');warnings.push('Skipped '+name+' • unsupported transport or authentication. Original retained.') }
            }
          } else {
            // Rulesync emits placeholders even when importing only a Markdown file.
            const useful=v=>v && typeof v==='object'?Object.values(v).some(useful):v!=null
            if(!from || Object.entries(obj).some(([k,v])=>!['version','$schema','targets'].includes(k) && useful(v))) add(kind,textOf(r),obj.targets)
          }
        }
      }
      return out
    }
    items.push(...decode(sources))
    result.items=items
    result.targets=routing.agents
    result.observers=routing.observers||[]
    const temp=()=>fs.mkdtempSync(join(scratch,'run-'))
    function engine(dir,t,action,kinds) {
      const pkg=t==='geminicli'?'rulesync-gemini':'rulesync'
      const cli=join(q.tools,'node_modules',pkg,'dist/cli/index.js')
      const home=temp()
      const proc=spawnSync(process.execPath,[cli, action,'--json','-t',t,'-f',kinds.join(',')],{
        cwd:dir,encoding:'utf8',timeout:30000,maxBuffer:8*1024*1024,
        env:{HOME:home,USERPROFILE:home,XDG_CONFIG_HOME:home,PATH:'/usr/bin:/bin',TMPDIR:scratch,NO_COLOR:'1'}
      })
      let response
      try { response=JSON.parse(proc.stdout) } catch { throw Error(t+' • Rulesync unavailable or timed out. Check Node and reinstall the adapter.') }
      check(proc.status===0 && response.success,t+' • '+action+' failed. Check '+kinds.join(', ')+' formats. '+(response.error?.code||''))
      for(const msg of response.warnings||[]) warnings.push(t+' • '+msg)
      return response.data.features
    }

    if(q.action==='scan') return result
    if(q.action==='mcp') {
      const file=q.file
      const raw=read(file)
      const parsed=file.endsWith('.toml')?toml.parse(raw):parse(raw,'MCP file')
      const servers=parsed.mcpServers||parsed.mcp_servers
      check(servers && typeof servers==='object','Expected mcpServers or mcp_servers')
      const dir=temp()
      const tool=parsed.mcp_servers?'codexcli':'claudecode'
      put(dir,parsed.mcp_servers?'.codex/config.toml':'.mcp.json',entry(raw))
      engine(dir,tool,'import',['mcp'])
      const candidates=decode({'.rulesync/mcp.jsonc':record(join(dir,'.rulesync/mcp.jsonc'))},tool)
      for(const i of candidates) {
        if(items.some(old=>key(old)===key(i))) warnings.push('Duplicate server • '+i.name+' • kept existing definition')
        else items.push({...i,targets:q.targets})
      }
      return result
    }
    if(q.action==='import') {
      for(const t of q.from) {
        check(targets.includes(t),'Unknown adapter')
        const dir=temp()
        for(const p of Object.keys(inventory[t])) {
          // Cursor permits bare glob patterns which YAML interprets as aliases.
          // Quote those only in the temporary input used for import.
          if(t==='cursor' && p.endsWith('.mdc')) {
            const normalized=textOf(native[p]).replace(/^---\r?\n[\s\S]*?\r?\n---(?=\r?\n|$)/,header=>
              header.replace(/^globs:[ \t]+(\*[^\r\n]*)$/m,(_,pattern)=>'globs: '+JSON.stringify(pattern)))
            markdown(normalized)
            put(dir,p,entry(normalized))
            continue
          }
          if(/\.md$/i.test(p) && (!p.includes('/skills/') || p.endsWith('/SKILL.md'))) markdown(textOf(native[p]))
          if(['.claude/settings.json','.codex/hooks.json'].includes(p) && textOf(native[p]).includes('# lmux-managed')) {
            const local=parse(textOf(native[p]),p)
            for(const [event,groups] of Object.entries(local.hooks||{})) {
              for(const group of groups) if(Array.isArray(group.hooks))
                group.hooks=group.hooks.filter(h=>!h.command?.includes('# lmux-managed'))
              local.hooks[event]=groups.filter(g=>g.hooks?.length!==0)
              if(!local.hooks[event].length) delete local.hooks[event]
            }
            notices.push('FS Terminal session hooks remain local • '+p)
            put(dir,p,entry(json(local)))
          } else put(dir,p,native[p])
        }
        const kinds=features.filter(f=>!excluded[t]?.includes(f))
        if(!Object.keys(inventory[t]).length) {notices.push(t+' • no native files');continue}
        engine(dir,t,'import',kinds)
        const tree=Object.fromEntries(files(dir,'.rulesync').map(p=>[p,record(join(dir,p))]))
        const found=decode(tree,t)
        // Project activity handlers belong to the opt-in switch, never to shared guardrails.
        for(const row of found.filter(i=>i.kind==='hooks' && i.text.includes('FSTERM_HOOK'))) {
          const strip=v=>Array.isArray(v)?v.filter(x=>!x?.command?.includes('FSTERM_HOOK')).map(strip):
            v && typeof v==='object'?Object.fromEntries(Object.entries(v).map(([k,val])=>[k,strip(val)])):v
          const clean=strip(parse(row.text,'hooks'))
          if(JSON.stringify(clean).includes('"command"')) row.text=json(clean)
          else found.splice(found.indexOf(row),1)
          notices.push(t+' • Configure activity reporting from Agents')
        }
        if(t==='codexcli' && inventory[t]['.codex/rules/rulesync.rules'])
          warnings.push('Codex prefix rules may not round-trip. Compare the native rules before applying.')
        if(!found.length) warnings.push(t+' • no recognized settings. Original files retained.')
        for(const item of found) {
          if(sensitive.test(item.text)) {warnings.push(t+' • review sensitive content outside FS Terminal: '+key(item));continue}
          const prior=items.find(i=>key(i)===key(item) || (i.kind==='rules' && item.kind==='rules' && markdown(i.text).body.trim()===markdown(item.text).body.trim()))
          if(prior) {
            if(prior.text.trim()===item.text.trim() || (item.kind==='rules' && markdown(prior.text).body.trim()===markdown(item.text).body.trim())) {
              prior.targets=unique([...prior.targets,t])
              notices.push('Duplicate • '+key(item)+' • '+t)
              continue
            }
            warnings.push('Conflict • '+key(item)+' • '+t+' differs. Kept both originals. Resolve before replacing.')
            continue
          }
          if(item.kind==='skills') {
            const skill=Object.keys(inventory[t]).find(p=>p.endsWith('/'+item.name+'/SKILL.md'))
            if(skill) item.folder=dirname(join(root,skill))
          }
          items.push(item)
        }
        result.targets=unique([...result.targets,t])
      }
      return result
    }
    if(q.action==='skill') {
      const directory=fs.statSync(q.file).isDirectory()
      const file=directory?join(q.file,'SKILL.md'):q.file
      check(basename(file)==='SKILL.md','Select a SKILL.md or its directory.')
      const s=textOf(record(safe(dirname(file),'SKILL.md')))
      const {meta}=markdown(s)
      check(safeName(meta.name) && !sensitive.test(s),'Invalid skill or sensitive content')
      check(!items.some(i=>i.kind==='skills' && i.name===meta.name),'Duplicate skill: '+meta.name)
      items.push({name:meta.name,kind:'skills',text:s,folder:directory?dirname(file):undefined,targets:q.targets})
      return result
    }
    const undo=q.action==='restore'
    const planned={}, owned={}, nextSources={...sources}, details={}
    let next
    if(undo) {
      check(exists(backup),'No backup')
      const last=JSON.parse(read(backup))
      Object.assign(planned,last.files)
      next=last.manifest
      for(const [p,rec] of Object.entries(planned)) if(digest(original(p))!==last.after[p]) warnings.push('Changed since backup • '+p)
    } else {
      check(['preview','sync'].includes(q.action),'Unknown operation')
      const enabled=unique(q.targets)
      check(enabled.every(t=>targets.includes(t)),'Unknown agent')
      const selected=q.items, assignments={}, names=new Set(), shared={}, issues={}
      const observers=unique(q.observers??result.observers)
      check(observers.every(t=>Object.hasOwn(reporters,t)),'Unknown session observer')
      const routes={agents:enabled,assignments,observers}
      check(!(sources['.rulesync/mcp.json'] && sources['.rulesync/mcp.jsonc']),'Resolve duplicate mcp.json and mcp.jsonc before syncing')
      const mcpFile=sources['.rulesync/mcp.jsonc']?'.rulesync/mcp.jsonc':sources['.rulesync/mcp.json']?'.rulesync/mcp.json':'.rulesync/mcp.jsonc'
      const servers={}
      const writeText=(p,s)=>{
        if(!sources[p] || textOf(sources[p])!==s) nextSources[p]=entry(s,sources[p]?.mode)
      }

      for(const i of selected) {
        const id=key(i)
        check(features.includes(i.kind) && safeName(i.name) && !names.has(id),'Invalid or duplicate item: '+id)
        names.add(id)
        check(i.targets.every(t=>targets.includes(t)),'Unsupported target for '+id)
        assignments[id]=unique(i.targets)
        check(!sensitive.test(i.text),'Remove sensitive content from '+id)
        if(i.kind==='mcp') {
          const server=parse(i.text,id)
          validateServer(server)
          if(reserved(i.name) && !sourcesOf[id]) {
            warnings.push('Preserving native FS Terminal server '+i.name+' outside shared management.')
            continue
          }
          servers[i.name]=server
          continue
        }
        if(i.kind==='rules' || i.kind==='skills') {
          const skill=i.kind==='skills', {meta,body}=markdown(i.text)
          check(body.trim(),'Empty content: '+id)
          if(skill) {
            check(meta.name===i.name && /^[a-z0-9]+(-[a-z0-9]+)*$/.test(i.name) && i.name.length<=64 && typeof meta.description==='string' && meta.description.trim() && meta.description.length<=1024,'SKILL.md needs a matching lowercase name and description: '+id)
            if(i.folder) {
              const folder=fs.realpathSync(i.folder)
              for(const part of fs.readdirSync(folder)) {
                check(!['.git','.env','node_modules'].includes(part),'Remove private or unrelated files from the skill folder')
                for(const file of files(folder,part)) {
                  if(file==='SKILL.md') continue
                  const rec=record(join(folder,file))
                  check(!/(^|\/)(\.env($|\.)|id_rsa|.*\.pem$)/i.test(file) && !sensitive.test(textOf(rec)),'Sensitive skill file: '+file)
                  nextSources['.rulesync/skills/'+i.name+'/'+file]=rec
                }
              }
            }
          }
          const p=sourcesOf[id] || (skill?'.rulesync/skills/'+i.name+'/SKILL.md':'.rulesync/rules/'+i.name+'.md')
          writeText(p,i.text)
        } else {
          check(i.name===i.kind,'Only one '+i.kind+' policy per project')
          const obj=parse(i.text,id)
          check(i.kind!=='hooks' || !json(obj).includes('# lmux-managed'),'Manage FS Terminal session hooks in Settings')
          check(obj[i.kind==='hooks'?'hooks':'permission'] || i.targets.some(t=>obj[t]),'Expected Rulesync '+i.kind+' configuration')
          writeText(sourcesOf[id]||'.rulesync/'+i.kind+'.jsonc',i.text)
        }
      }
      for(const [id,p] of Object.entries(sourcesOf)) if(!names.has(id) && !id.startsWith('mcp/')) {
        delete nextSources[p]
        if(id.startsWith('skills/')) for(const f in nextSources) if(f.startsWith(dirname(p)+'/')) delete nextSources[f]
      }
      if(Object.keys(servers).length || sources[mcpFile]) {
        let raw=sources[mcpFile]?textOf(sources[mcpFile]):'{}'
        const prior=parse(raw,mcpFile).mcpServers||{}
        for(const n of unique([...Object.keys(prior),...Object.keys(servers)]))
          if(!same(prior[n],servers[n])) raw=jsonc.applyEdits(raw,jsonc.modify(raw,['mcpServers',n],servers[n],{formattingOptions:{insertSpaces:true,tabSize:2}}))
        writeText(mcpFile,raw)
      }
      routes.assignments=Object.fromEntries(Object.entries(assignments).sort())
      writeText(route,json(routes))
      const sourceHashes=hashes(nextSources)
      for(const p of unique([...Object.keys(sources),...Object.keys(nextSources)])) planned[p]=nextSources[p]||null
      if(same(sourceHashes,old.sources) && Object.values(drift).every(a=>!a.length)) {
        result.changes=[]
        result.notices.push('Already synchronized • hashes match')
        return result
      }
      for(const t of enabled) {
        const dir=temp(), kinds=new Set(), active=selected.filter(i=>i.targets.includes(t) && (i.kind!=='mcp' || servers[i.name]))
        const start=warnings.length
        const ext=t==='geminicli'?'.json':'.jsonc'
        const mcpServers={}
        let roots=0
        for(const i of active) {
          if(excluded[t]?.includes(i.kind)) {warnings.push(t+' • '+i.kind+' cannot be enforced from project files for this agent. Not applied.');continue}
          kinds.add(i.kind)
          if(i.kind==='mcp') {
            const server={...servers[i.name]}
            delete server.targets
            mcpServers[i.name]=server
          } else if(i.kind==='skills' || i.kind==='rules') {
            const skill=i.kind==='skills', {meta,body}=markdown(i.text)
            meta.targets=['*']
            if(!skill && meta.root===true) roots++
            const prefix='.rulesync/skills/'+i.name+'/'
            if(skill) for(const [f,rec] of Object.entries(nextSources)) if(f.startsWith(prefix)) put(dir,f,rec)
            put(dir,skill?prefix+'SKILL.md':'.rulesync/rules/'+i.name+'.md',entry(front(meta,body)))
          } else put(dir,'.rulesync/'+i.kind+ext,entry(json(parse(i.text,i.kind))))
        }
        check(roots<=1,t+' has multiple root rules. Keep one root or adjust the recipients.')
        if(observers.includes(t)) {
          const p='.rulesync/hooks'+ext
          const policy=kinds.has('hooks')?parse(read(join(dir,p)),p):{version:1}
          put(dir,p,entry(json(addObserver(t,policy))))
          kinds.add('hooks')
          notices.push(t+' • FS Terminal activity reporting enabled. Requires native hook approval where applicable.')
        }
        if(kinds.has('mcp')) put(dir,'.rulesync/mcp'+ext,entry(json({mcpServers})))
        if(!kinds.size) { issues[t]=warnings.slice(start); continue }
        const output=engine(dir,t,'generate',[...kinds])
        for(const k of kinds) if(!output[k]?.count) warnings.push(t+' • '+k+' produced no files. Check compatibility.')
        issues[t]=warnings.slice(start)
        for(const part of fs.readdirSync(dir)) {
          if(part==='.rulesync') continue
          for(const p of files(dir,part)) {
            check(catalog[t].some(prefix=>p===prefix || p.startsWith(prefix+'/')),t+' • unexpected output '+p)
            const rec=record(join(dir,p))
            const skillSource=Object.keys(nextSources).find(f=>f.startsWith('.rulesync/skills/') && p.endsWith(f.slice(9)))
            if(skillSource) rec.mode=nextSources[skillSource].mode
            if(shared[p]) {
              check(same(shared[p].rec,rec),'Incompatible output for '+p+' shared by '+shared[p].agents.join(', ')+' and '+t)
              shared[p].agents.push(t)
            } else shared[p]={rec,agents:[t]}
          }
        }
      }
      for(const [p,{rec,agents}] of Object.entries(shared)) {
        let readers=targets.filter(t=>catalog[t].some(f=>p===f || p.startsWith(f+'/')) && !agents.includes(t))
        if(p.startsWith('.agents/skills/') && !agents.includes('geminicli')) readers.push('geminicli')
        if(readers.length && (p==='AGENTS.md'||(p.startsWith('.agents/skills/') && p.endsWith('/SKILL.md'))))
          warnings.push(p+' is also discoverable by '+readers.join(', ')+'. A shared path cannot enforce exclusion.')
        const prior=old.owned[p]
        const current=original(p)
        let base=prior?prior.base:current
        let file=rec
        if(prior && digest(current)!==prior.hash) {
          warnings.push('Native drift • '+p+' • review before replacing')
          if(current && /\.(jsonc?|toml)$/.test(p) && !p.includes('/skills/')) base=current
        }
        if(base && /\.(jsonc?|toml)$/.test(p) && !p.includes('/skills/')) {
          const isToml=p.endsWith('.toml')
          const obj=r=>isToml?toml.parse(textOf(r)):parse(textOf(r),p)
          const originalTree=obj(base), generated=obj(rec)
          validateObject(originalTree);validateObject(generated)
          // An MCP definition is one unit. Changing transport must not leave the
          // other transport's command, args, credentials or URL attached.
          const baseServers=serverMap(originalTree), generatedServers=serverMap(generated)
          const take=Object.keys(generatedServers).filter(name=>Object.hasOwn(baseServers,name))
          for(const name of take) {
            check(!reserved(name),'Reserved native FS Terminal server: '+name)
            warnings.push('Adopt existing MCP • '+name+' in '+p+' • disabling removes this definition after backup')
            delete baseServers[name]
          }
          if(take.length) {
            let raw=textOf(base)
            if(isToml) raw=toml.stringify(originalTree)
            else {
              const fields=originalTree.mcpServers?['mcpServers']:originalTree.mcp_servers?['mcp_servers']:['mcp','servers']
              for(const name of take) raw=jsonc.applyEdits(raw,jsonc.modify(raw,[...fields,name],undefined,{}))
            }
            base=entry(raw,base.mode)
          }
          // Keep unrelated native keys, including the user's existing MCP servers.
          const merge=(a,b,where)=>{
            if(a===undefined || same(a,b)) return b
            if(Array.isArray(a) && Array.isArray(b)) return [...a,...b.filter(v=>!a.some(u=>same(u,v)))]
            if(a && b && typeof a==='object' && typeof b==='object' && !Array.isArray(a) && !Array.isArray(b)) {
              const copy={...a}
              for(const [k,v] of Object.entries(b)) copy[k]=merge(a[k],v,where+'.'+k)
              return copy
            }
            warnings.push('Value conflict • '+where+' • generated value replaces the original')
            return b
          }
          const merged=merge(originalTree,generated,p)
          let raw=textOf(base)
          if(!same(originalTree,merged)) {
            if(isToml) {
              raw=toml.stringify(merged)
              warnings.push(p+' • TOML formatting and comments may change. Original saved privately.')
            } else for(const k in generated) if(!same(originalTree[k],merged[k]))
              raw=jsonc.applyEdits(raw,jsonc.modify(raw,[k],merged[k],{formattingOptions:{insertSpaces:true,tabSize:2}}))
          }
          file=entry(raw,base.mode)
        } else if(current) {
          file.mode=current.mode
          if(!prior && digest(current)!==digest(file)) warnings.push('Existing file • '+p+' • review replacement or import it first')
        }
        if(!prior && current && p.includes('/skills/')) {
          // Adopting a skill transfers ownership. Keep the original privately for undo.
          if(p.endsWith('/SKILL.md')) warnings.push('Adopt existing skill • '+p+' • turning it off will remove this copy')
          base=null
        }
        if(!p.includes('/skills/') && /\.(jsonc?|toml)$/.test(p)) {
          const generated=p.endsWith('.toml')?toml.parse(textOf(rec)):parse(textOf(rec),p)
          generatedViews[p]='Generated settings (unrelated native keys are retained)\n'+json(generated)
        }
        planned[p]=file
        owned[p]={base,agents,hash:digest(file)}
        details[p]=agents.join(', ')
      }
      for(const [p,info] of Object.entries(old.owned)) if(!owned[p]) {
        if(digest(original(p))!==info.hash) {warnings.push('Preserved externally changed file • '+p);continue}
        planned[p]=info.base
        if(info.base) warnings.push('Restoring pre-existing native file • '+p+' • it may still be active')
      }
      for(const t of targets) {
        for(const [p,rec] of Object.entries(planned)) {
          if(!catalog[t].some(f=>p===f || p.startsWith(f+'/')) && !owned[p]?.agents.includes(t)) continue
          if(rec) inventory[t][p]=digest(rec)
          else delete inventory[t][p]
        }
      }
      next={owned,sources:sourceHashes,inventory,issues}
    }
    const before={}, after={}, changes=[]
    for(const [p,rec] of Object.entries(planned)) {
      const was=original(p)
      if(digest(was)===digest(rec)) continue
      before[p]=was
      after[p]=digest(rec)
      const diff=rec && !data(rec).includes(0) && !sensitive.test(textOf(rec)) && !/settings\.json|\.toml$|\.mcp\.json|mcp\.json|opencode\.json/.test(p)
      changes.push({path:p,action:!rec?'Remove':was?'Update':'Create',agents:details[p]||'',preview:generatedViews[p]?.slice(0,12000) || (diff?textOf(rec).slice(0,12000):null) || ''})
    }
    result.changes=changes
    result.token=hash(json([revision,after,undo,warnings]))
    if(!q.confirm) return result
    check(q.confirm===result.token,'Preview expired. Review again.')
    const done=[]
    mkdir(state)
    const lock=join(state,'writing')
    fs.mkdirSync(lock)
    try {
      check(same(old,exists(db)?JSON.parse(read(db)):{owned:{},sources:{},inventory:{}}),'Concurrent update')
      const snapshot={files:before,after,manifest:old}
      for(const [p,info] of Object.entries(owned)) if(!old.owned[p] && !Object.hasOwn(before,p) && original(p)) {
        before[p]=original(p);after[p]=digest(before[p])
      }
      if(exists(backup)) privateWrite(join(state,'history',hash(read(backup))+'.json'),read(backup))
      privateWrite(join(state,'pending.json'),json(snapshot))
      try {
        for(const {path:p} of changes) {
          check(digest(original(p))===digest(before[p]),'File changed since preview: '+p)
          put(root,p,planned[p]);done.push(p)
        }
        fs.rmSync(join(state,'launch-v1.json'),{force:true})
        privateWrite(db,json(next))
        fs.renameSync(join(state,'pending.json'),backup)
      } catch(e) {
        for(const p of done.reverse()) put(root,p,before[p])
        privateWrite(db,json(old))
        throw e
      }
    } finally { fs.rmdirSync(lock) }
    // A failed cache write just forces a full hash check next launch.
    try { cacheLaunch(root,state,next) } catch {}
    return {...result,applied:true}
  }
}
if(require.main===module) {
  try { process.stdout.write(JSON.stringify(run(JSON.parse(fs.readFileSync(0,'utf8'))))) }
  catch(e) { process.stdout.write(JSON.stringify({error:e.message.split('\n')[0].slice(0,300)})) }
}
module.exports={run,catalog,targets,hash}
