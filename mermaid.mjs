import { renderMermaidASCII } from 'beautiful-mermaid'

const { sources, width } = JSON.parse(await Bun.stdin.text())
const options = { colorMode: 'none', paddingX: 3, paddingY: 2, boxBorderPadding: 1 }

function render(source) {
  // The library expects one statement per line and spaces around flowchart arrows.
  if (/^\s*(graph|flowchart)\s/i.test(source)) {
    if (!/[\[({|"']/.test(source)) source = source.replaceAll(/;\s*/g, '\n')
    source = source.replaceAll(/([\w\]})])-->(?=\w)/g, '$1 --> ')
    if (/-->\s*$/m.test(source)) return null
  }
  // The library measures UTF-16 units. Reserve a second cell for wide glyphs
  // during layout, then remove the extra character before Neovim displays it.
  const pad = '\u200b'
  const input = source.includes(pad) ? source : source.replace(/[^\x00-\x7f]/gu, char =>
    char.length === 1 && Bun.stringWidth(char) === 2 ? char + pad : char
  )
  let text = renderMermaidASCII(input, options)
  if (input !== source) text = text.replaceAll(pad, '')
  if (!text.trim()) return null
  const lines = text.trimEnd().split('\n').map(line => line.trimEnd())
  if (lines.some(line => Bun.stringWidth(line) > width)) {
    const vertical = source.replace(/^(\s*(?:graph|flowchart))\s+LR\b/i, '$1 TD')
    if (vertical !== source) return render(vertical)
    return null
  }
  return lines
}

process.stdout.write(JSON.stringify(sources.map(source => {
  try {
    return render(source)
  } catch {
    // A bad diagram must not suppress the other diagrams in the comment.
    return null
  }
})))
