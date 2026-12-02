import type { Hook, Register } from 'claude-code'

async function outPath($: Parameters<Hook<'session.start'>>[0]): Promise<string> {
  const { stdout } = await $.process.run(['/usr/bin/printenv', 'HOME'])
  return `${stdout.trim()}/.claude/usage-widget/usage.json`
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    const result = await next(e)
    const { rateLimits } = await $.session.usage()
    if (!rateLimits.length) return result
    await $.fs.write(await outPath($),
      JSON.stringify({ updatedAt: await $.clock.now(), rateLimits }, null, 2))
    return result
  })

  on('session.measure', async ($, e, next) => {
    await $.fs.write(await outPath($), JSON.stringify({
      updatedAt: await $.clock.now(), rateLimits: e.rateLimits,
    }, null, 2))
    return next(e)
  })
}
