import type { PublicClient } from 'viem'

export const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms))

/** Retries a rate-limited RPC call with a growing pause, then gives up with the last error. */
export async function withBackoff<T>(fn: () => Promise<T>, tries = 4): Promise<T> {
  let lastError: unknown
  for (let i = 0; i < tries; i++) {
    try {
      return await fn()
    } catch (error) {
      lastError = error
      await sleep(350 * 2 ** i)
    }
  }
  throw lastError
}

/**
 * Estimates the block a coin was created in from its timestamp and the chain's recent block rate,
 * so a scan only covers the coin's own lifetime. Returns undefined when the rate cannot be measured.
 */
export async function estimateBlockAt(client: PublicClient, head: bigint, createdAtSec: number): Promise<bigint | undefined> {
  try {
    const span = 1_000n
    if (head <= span) return undefined
    const [latest, earlier] = await withBackoff(() => Promise.all([client.getBlock({ blockNumber: head }), client.getBlock({ blockNumber: head - span })]))
    const seconds = Number(latest.timestamp - earlier.timestamp)
    if (seconds <= 0) return undefined
    const blocksPerSecond = Number(span) / seconds
    const ageSeconds = Math.max(0, Number(latest.timestamp) - createdAtSec)
    const blocksBack = BigInt(Math.ceil(ageSeconds * blocksPerSecond))
    // Leave slack for uneven block times.
    const slack = 2_000n
    const estimate = head - blocksBack - slack
    return estimate < 0n ? 0n : estimate
  } catch {
    return undefined
  }
}
