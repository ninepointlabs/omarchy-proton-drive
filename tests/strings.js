// Checks the English catalog against the keys the QML uses. Keys built at run
// time ("status." + kind + "ing") are expanded here from the job kinds.
const fs = require("node:fs")
const path = require("node:path")

const root = process.argv[2]
const catalog = JSON.parse(fs.readFileSync(path.join(root, "i18n", "en.json"), "utf8"))
const Model = require(path.join(root, "Model.js"))

const wanted = new Set()
for (const file of fs.readdirSync(root).filter((name) => name.endsWith(".qml"))) {
  const source = fs.readFileSync(path.join(root, file), "utf8")
  for (const match of source.matchAll(/strings\.tn?\("([^"]+)"[,)]/g)) wanted.add(match[1])
}
for (const kind of ["download", "upload", "trash"]) {
  wanted.add(`status.${kind}ing`)
  wanted.add(`status.${kind}Done`)
  wanted.add(`notify.${kind}Failed`)
}
for (const kind of ["download", "upload"]) wanted.add(`notify.${kind}Done`)
for (const section of Model.SECTIONS) wanted.add(`section.${section.path}`)

const missing = [...wanted].filter((key) => !(key in catalog))
const unused = Object.keys(catalog).filter((key) => !wanted.has(key))
if (missing.length > 0) {
  console.error("missing from i18n/en.json: " + missing.join(", "))
  process.exit(1)
}
if (unused.length > 0) {
  console.error("unused in i18n/en.json: " + unused.join(", "))
  process.exit(1)
}
console.log(`ok (${wanted.size} keys)`)
