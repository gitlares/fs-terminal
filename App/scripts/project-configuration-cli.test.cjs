// Optional acceptance test. Uses installed CLIs with fresh, private homes and loopback fixtures.
const fs=require('node:fs'),os=require('node:os'),path=require('node:path')
const assert=require('node:assert/strict')
const {promisify}=require('node:util')
const {execFile,spawn}=require('node:child_process')
const {run}=require('../Resources/ProjectConfiguration/bridge.cjs')
const tools=path.resolve(__dirname,'../.build/config-tools')
const sdk=require('node:module').createRequire(path.join(tools,'package.json'))
const {McpServer}=sdk('@modelcontextprotocol/sdk/server/mcp.js')
const {StdioServerTransport}=sdk('@modelcontextprotocol/sdk/server/stdio.js')
const {StreamableHTTPServerTransport}=sdk('@modelcontextprotocol/sdk/server/streamableHttp.js')
function makeServer() {
  const server=new McpServer({name:'local-fixture',version:'1.0.0'})
  server.registerTool('read_notes',{description:'Example read-only tool'},async()=>({content:[{type:'text',text:'Sample'}]}))
  return server
}
async function acceptance() {
  const base=fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(),'fs-cli-')))
  const project=path.join(base,'Nuboo'), home=path.join(base,'home')
  const env={HOME:home,PATH:process.env.PATH,CODEX_HOME:home+'/.codex',GEMINI_CLI_HOME:home,CLAUDE_CONFIG_DIR:home+'/.claude',CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC:'1',NO_COLOR:'1',TERM:'dumb'}
  const options={cwd:project,env,timeout:20000}
  const http=require('node:http').createServer(async (req,res)=>{
    const transport=new StreamableHTTPServerTransport({sessionIdGenerator:undefined,enableJsonResponse:true})
    const api=makeServer()
    res.on('close',()=>api.close())
    await api.connect(transport)
    await transport.handleRequest(req,res)
  })
  try {
    for(const p of [project,env.CODEX_HOME,env.CLAUDE_CONFIG_DIR,home+'/.gemini']) fs.mkdirSync(p,{recursive:true})
    fs.writeFileSync(env.CODEX_HOME+'/config.toml','[projects.'+JSON.stringify(project)+']\ntrust_level="trusted"\n')
    fs.writeFileSync(home+'/.gemini/trustedFolders.json',JSON.stringify({[project]:'TRUST_FOLDER'}))
    await new Promise((resolve,reject)=>http.once('error',reject).listen(0,'127.0.0.1',resolve))
    const targets=['claudecode','geminicli','codexcli']
    const item=(kind,name,content)=>({kind,name,text:typeof content==='string'?content:JSON.stringify(content),targets})
    const request={tools,state:base+'/state',project,action:'preview',targets,items:[
      item('rules','project','---\nroot: true\n---\nCheck references before publishing.\n'),
      item('permissions','permissions',{permission:{bash:{'git push':'deny'}}}),
      item('skills','audit-notes','---\nname: audit-notes\ndescription: Review notes\n---\nRead the notes only when requested.\n'),
      item('mcp','local-notes',{type:'stdio',command:process.execPath,args:[__filename,'--fixture']}),
      item('mcp','reference',{type:'http',url:'http://127.0.0.1:'+http.address().port+'/mcp'})]}
    const plan=run(request)
    run({...request,revision:plan.revision,confirm:plan.token})
    async function cli(name,args,expected) {
      const result=await promisify(execFile)(name,args,options)
      const stdout=result.stdout+"\n"+result.stderr
      console.log(name,args.join(' '),stdout.split('\n').filter(s=>/notes|reference|Pending|Connected/.test(s)).join(' ').slice(0,300))
      for(const test of expected) assert.match(stdout,test)
    }
    await cli('codex',['mcp','list'],[/local-notes/,/reference/])
    const cp=spawn('codex',['app-server','--listen','stdio://'],{cwd:project,env})
    try {
      const send=(id,method,params)=>cp.stdin.write(JSON.stringify({id,method,params})+'\n')
      await new Promise((resolve,reject)=>{
        const timer=setTimeout(()=>reject(Error('Codex skills timeout')),15000)
        cp.once('exit',()=>clearTimeout(timer))
        require('node:readline').createInterface({input:cp.stdout}).on('line',line=>{
          const msg=JSON.parse(line)
          if(msg.id===1) {send(undefined,'initialized',{});send(2,'skills/list',{cwds:[project],forceReload:true})}
          if(msg.id===2) {
            clearTimeout(timer)
            if(msg.result?.data.flatMap(x=>x.skills).some(s=>s.enabled && s.name==='audit-notes' && s.path.startsWith(project+'/'))) resolve()
            else reject(Error('Codex did not find the project skill'))
          }
        })
        send(1,'initialize',{clientInfo:{name:'project_check',title:'Test',version:'1.0'}})
      })
      console.log('Codex skills/list • audit-notes enabled')
    } finally {cp.stdin.end();cp.kill()}
    await cli('claude',['mcp','get','local-notes'],[/Project config/,/local-notes/])
    await cli('claude',['mcp','get','reference'],[/Project config/,/reference/])
    await cli('gemini',['skills','list'],[/audit-notes.*Enabled/])
    await cli('gemini',['mcp','list'],[/local-notes.*Connected/,/reference.*Connected/])
    console.log('PASS native CLI discovery in a project without Git')
  } finally {http.close();http.closeAllConnections();fs.rmSync(base,{recursive:true,force:true})}
}
if(process.argv[2]==='--fixture') makeServer().connect(new StdioServerTransport())
else acceptance().catch(e=>{console.error(e.message);process.exitCode=1})
