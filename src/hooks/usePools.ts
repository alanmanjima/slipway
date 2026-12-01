import { useMemo } from 'react'
import { erc20Abi, type Address } from 'viem'
import { useAccount, useReadContract, useReadContracts } from 'wagmi'
import { factoryAbi, pairAbi } from '@/lib/abis'
import { CHAIN_ID, FACTORY_ADDRESS, STABLE_FACTORY_ADDRESS, USDC_ADDRESS, type PoolKind } from '@/lib/contracts'

export interface TokenMeta {
  address: Address
  symbol: string
  decimals: number
}

export interface Pool {
  address: Address
  kind: PoolKind
  token0: TokenMeta
  token1: TokenMeta
  feeBps: number
  reserve0: bigint
  reserve1: bigint
  totalSupply: bigint
  userLp: bigint
}

/** Pool value in raw USDC (6 decimals): twice the USDC side. Undefined when the pool holds no USDC. */
export function poolTvl(pool: Pool): bigint | undefined {
  const usdc = USDC_ADDRESS.toLowerCase()
  if (pool.token0.address.toLowerCase() === usdc) return pool.reserve0 * 2n
  if (pool.token1.address.toLowerCase() === usdc) return pool.reserve1 * 2n
  return undefined
}

const MAX_POOLS = 60
const POLL_MS = 15_000
const CALLS_PER_POOL = 7
const ZERO = '0x0000000000000000000000000000000000000000'

/** Symbol and decimals for a set of token addresses (deduplicated). */
export function useTokenMetas(addresses: readonly Address[]): Map<string, TokenMeta> {
  const unique = useMemo(() => [...new Set(addresses.map((a) => a.toLowerCase()))] as Address[], [addresses])
  const { data } = useReadContracts({
    contracts: unique.flatMap((address) => [
      { address, abi: erc20Abi, functionName: 'symbol', chainId: CHAIN_ID } as const,
      { address, abi: erc20Abi, functionName: 'decimals', chainId: CHAIN_ID } as const,
    ]),
    query: { enabled: unique.length > 0, staleTime: 60_000 },
  })
  return useMemo(() => {
    const map = new Map<string, TokenMeta>()
    unique.forEach((address, i) => {
      const symbol = data?.[i * 2]?.result as string | undefined
      const decimals = data?.[i * 2 + 1]?.result as number | undefined
      if (symbol !== undefined && decimals !== undefined) map.set(address, { address, symbol, decimals: Number(decimals) })
    })
    return map
  }, [data, unique])
}

/** All pair addresses created by one factory. */
function usePairAddresses(factory: Address | undefined) {
  const lenQuery = useReadContract({
    address: factory,
    abi: factoryAbi,
    functionName: 'allPairsLength',
    chainId: CHAIN_ID,
    query: { enabled: !!factory, refetchInterval: POLL_MS },
  })
  const count = Math.min(Number(lenQuery.data ?? 0n), MAX_POOLS)
  const addrQuery = useReadContracts({
    contracts: Array.from({ length: count }, (_, i) => ({
      address: factory as Address,
      abi: factoryAbi,
      functionName: 'allPairs',
      args: [BigInt(i)],
      chainId: CHAIN_ID,
    })),
    query: { enabled: !!factory && count > 0 },
  })
  const addresses = useMemo(
    () => (addrQuery.data ?? []).map((r) => r.result as Address | undefined).filter((a): a is Address => !!a),
    [addrQuery.data],
  )
  return { addresses, isLoading: lenQuery.isLoading || addrQuery.isLoading }
}

export function usePools() {
  const { address: user } = useAccount()
  const standard = usePairAddresses(FACTORY_ADDRESS)
  const stable = usePairAddresses(STABLE_FACTORY_ADDRESS)

  const entries = useMemo(
    () => [
      ...standard.addresses.map((address) => ({ address, kind: 'standard' as PoolKind })),
      ...stable.addresses.map((address) => ({ address, kind: 'stable' as PoolKind })),
    ],
    [standard.addresses, stable.addresses],
  )

  const detailQuery = useReadContracts({
    contracts: entries.flatMap(({ address }) => {
      const base = { address, abi: pairAbi, chainId: CHAIN_ID } as const
      return [
        { ...base, functionName: 'token0' },
        { ...base, functionName: 'token1' },
        { ...base, functionName: 'feeBps' },
        { ...base, functionName: 'reserve0' },
        { ...base, functionName: 'reserve1' },
        { ...base, functionName: 'totalSupply' },
        { ...base, functionName: 'balanceOf', args: [user ?? ZERO] },
      ] as const
    }),
    query: { enabled: entries.length > 0, refetchInterval: POLL_MS },
  })

  const tokenAddrs = useMemo(() => {
    const out: Address[] = []
    entries.forEach((_, i) => {
      const t0 = detailQuery.data?.[i * CALLS_PER_POOL]?.result as Address | undefined
      const t1 = detailQuery.data?.[i * CALLS_PER_POOL + 1]?.result as Address | undefined
      if (t0) out.push(t0)
      if (t1) out.push(t1)
    })
    return out
  }, [detailQuery.data, entries])
  const metas = useTokenMetas(tokenAddrs)

  const pools = useMemo<Pool[]>(() => {
    const out: Pool[] = []
    entries.forEach(({ address, kind }, i) => {
      const r = (n: number) => detailQuery.data?.[i * CALLS_PER_POOL + n]?.result
      const t0 = metas.get(String(r(0)).toLowerCase())
      const t1 = metas.get(String(r(1)).toLowerCase())
      if (!t0 || !t1 || r(2) === undefined) return
      out.push({
        address,
        kind,
        token0: t0,
        token1: t1,
        feeBps: Number(r(2)),
        reserve0: r(3) as bigint,
        reserve1: r(4) as bigint,
        totalSupply: r(5) as bigint,
        userLp: user ? (r(6) as bigint) : 0n,
      })
    })
    return out
  }, [entries, detailQuery.data, metas, user])

  const isLoading = standard.isLoading || stable.isLoading || detailQuery.isLoading
  return { pools, isLoading, configured: !!FACTORY_ADDRESS }
}
