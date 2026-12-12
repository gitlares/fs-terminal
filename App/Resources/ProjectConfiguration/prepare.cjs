// Runs once, only in the fresh private npm install. Keep licenses and runtime files.
const fs = require('node:fs')
const path = require('node:path')
const installed = require('node:module').createRequire(path.resolve('package.json'))
for (const pkg of ['rulesync','rulesync-gemini','js-yaml','jsonc-parser','smol-toml']) installed.resolve(pkg)
function compact(dir) {
  for(const item of fs.readdirSync(dir,{withFileTypes:true})) {
    const file=path.join(dir,item.name)
    if(item.isDirectory()) compact(file)
    else if(item.isFile() && /(?:\.map|\.d\.[cm]?ts)$/.test(item.name)) fs.unlinkSync(file)
  }
}
compact('node_modules')
