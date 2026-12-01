import type { Register, SessionRateLimit } from 'claude-code'

const OUT = '/Users/muhammad.mukhbit/.claude/usage-widget/usage.json'

function summary(rateLimits: readonly SessionRateLimit[]): string | undefined {
  if (!rateLimits.length) return 'usage: no limits reported'
  return rateLimits.map(r => `${r.kind} ${r.percentUsed}%`).join(' · ')
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    const { rateLimits } = await $.session.usage()
    await $.fs.write(OUT, JSON.stringify({ updatedAt: await $.clock.now(), rateLimits }, null, 2))
    $.ui.status(summary(rateLimits))
    return result
  })

  on('session.measure', async ($, e, next) => {
    await $.fs.write(OUT, JSON.stringify({
      updatedAt: await $.clock.now(), rateLimits: e.rateLimits,
    }, null, 2))
    $.ui.status(summary(e.rateLimits))
    return next(e)
  })
}
