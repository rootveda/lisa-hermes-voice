/**
 * Strip Gemma / local-llama channel markup from assistant text shown in chat.
 * Lisa: gemma4 via llama-server emits `<|channel>thought` … `<channel|>` blocks.
 */
export function sanitizeGemmaDisplayText(text: string): string {
  const parts = text.split(/(```[\s\S]*?```)/g)
  return parts
    .map((part, i) => {
      if (i % 2 === 1) return part
      return part
        .replace(
          /<\|channel>thought[\s\S]*?(?:<\|channel\|>|<channel\|>|<\/channel>)/gi,
          '',
        )
        .replace(/<\|?\/?channel\|?>/gi, '')
        .replace(/^\s*thought(?=[A-Za-z])/i, '')
        .replace(/^\s*thought\b[\s:,\-]*/i, '')
    })
    .join('')
    .trim()
}
