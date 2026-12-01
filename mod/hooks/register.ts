import type { Register } from 'claude-code'

const OUT = '/Users/muhammad.mukhbit/.claude/usage-widget/usage.json'

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    const { rateLimits } = await $.session.usage()
    await $.fs.write(OUT, JSON.stringify({ updatedAt: await $.clock.now(), rateLimits }, null, 2))
    return result
  })

  on('session.measure', async ($, e, next) => {
    await $.fs.write(OUT, JSON.stringify({
      updatedAt: await $.clock.now(), rateLimits: e.rateLimits,
    }, null, 2))
    return next(e)
  })
}
