import type { Address } from 'viem'
import type { Pool, TokenMeta } from '@/hooks/usePools'

export interface Route {
  /** Pools to swap through, in order. */
  pairs: Address[]
  /** Tokens along the route: path[0] is the input, path[last] the output. */
  path: Address[]
}

const MAX_HOPS = 3
const MAX_ROUTES = 10

/** Every distinct token that appears in a funded pool. */
export function poolTokens(pools: readonly Pool[]): TokenMeta[] {
  const map = new Map<string, TokenMeta>()
  for (const p of pools) {
    map.set(p.token0.address.toLowerCase(), p.token0)
    map.set(p.token1.address.toLowerCase(), p.token1)
  }
  return [...map.values()]
}

/** Enumerate simple routes (no repeated token or pool) of up to three hops. */
export function findRoutes(pools: readonly Pool[], tokenIn: Address, tokenOut: Address): Route[] {
  const inKey = tokenIn.toLowerCase()
  const outKey = tokenOut.toLowerCase()
  if (inKey === outKey) return []
  const routes: Route[] = []

  const walk = (current: string, pairs: Address[], path: Address[]) => {
    if (routes.length >= MAX_ROUTES * 3 || pairs.length >= MAX_HOPS) return
    for (const pool of pools) {
      if (pairs.includes(pool.address)) continue
      const t0 = pool.token0.address.toLowerCase()
      const t1 = pool.token1.address.toLowerCase()
      if (t0 !== current && t1 !== current) continue
      const next = t0 === current ? pool.token1.address : pool.token0.address
      if (path.some((p) => p.toLowerCase() === next.toLowerCase())) continue
      const nextPairs = [...pairs, pool.address]
      const nextPath = [...path, next]
      if (next.toLowerCase() === outKey) routes.push({ pairs: nextPairs, path: nextPath })
      else walk(next.toLowerCase(), nextPairs, nextPath)
    }
  }
  walk(inKey, [], [tokenIn])
  return routes.sort((a, b) => a.pairs.length - b.pairs.length).slice(0, MAX_ROUTES)
}

