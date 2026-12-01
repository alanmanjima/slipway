import { useMemo } from 'react'
import { erc20Abi, type Address } from 'viem'
import { useAccount, useReadContract, useReadContracts } from 'wagmi'
import { launchpadAbi, memeTokenAbi } from '@/lib/abis'
import { CHAIN_ID, LAUNCHPAD_ADDRESS } from '@/lib/contracts'

export interface Launch {
  token: Address
  name: string
  symbol: string
  creator: Address
  description: string
  virtualUsdc: bigint
  virtualTokens: bigint
  realUsdc: bigint
  graduated: boolean
  pair: Address
  createdAt: number
  progressBps: number
  balance: bigint
}

const MAX_LAUNCHES = 30
const POLL_MS = 10_000
const TOTAL_SUPPLY_TOKENS = 1_000_000_000n
const CALLS_PER_TOKEN = 5

/** Market cap in raw USDC units, derived from the curve's virtual reserves. */
export function marketCapRaw(l: Pick<Launch, 'virtualUsdc' | 'virtualTokens'>): bigint {
  if (l.virtualTokens === 0n) return 0n
  return (l.virtualUsdc * TOTAL_SUPPLY_TOKENS * 10n ** 18n) / l.virtualTokens
}

export function useLaunchpadConfig() {
  const target = useReadContract({
    address: LAUNCHPAD_ADDRESS,
    abi: launchpadAbi,
    functionName: 'graduationTargetUsdc',
    chainId: CHAIN_ID,
    query: { enabled: !!LAUNCHPAD_ADDRESS, staleTime: Infinity },
  })
  return { graduationTarget: target.data }
}

export function useLaunches(limit = MAX_LAUNCHES) {
  const { address: user } = useAccount()
  const lenQuery = useReadContract({
    address: LAUNCHPAD_ADDRESS,
    abi: launchpadAbi,
    functionName: 'tokensLength',
    chainId: CHAIN_ID,
    query: { enabled: !!LAUNCHPAD_ADDRESS, refetchInterval: POLL_MS },
  })
  const total = Number(lenQuery.data ?? 0n)
  const shown = Math.min(total, limit)

  const addrQuery = useReadContracts({
    contracts: Array.from({ length: shown }, (_, i) => ({
      address: LAUNCHPAD_ADDRESS as Address,
      abi: launchpadAbi,
      functionName: 'tokenAt',
      args: [BigInt(total - 1 - i)],
      chainId: CHAIN_ID,
    })),
    query: { enabled: !!LAUNCHPAD_ADDRESS && shown > 0, refetchInterval: POLL_MS },
  })
  const tokens = useMemo(
    () => (addrQuery.data ?? []).map((r) => r.result as Address | undefined).filter((a): a is Address => !!a),
    [addrQuery.data],
  )

  const detailQuery = useReadContracts({
    contracts: tokens.flatMap((token) => {
      const pad = { address: LAUNCHPAD_ADDRESS as Address, abi: launchpadAbi, chainId: CHAIN_ID } as const
      return [
        { ...pad, functionName: 'getCurve', args: [token] },
        { ...pad, functionName: 'progressBps', args: [token] },
        { address: token, abi: memeTokenAbi, functionName: 'name', chainId: CHAIN_ID },
        { address: token, abi: memeTokenAbi, functionName: 'symbol', chainId: CHAIN_ID },
        {
          address: token,
          abi: erc20Abi,
          functionName: 'balanceOf',
          args: [user ?? '0x0000000000000000000000000000000000000000'],
          chainId: CHAIN_ID,
        },
      ] as const
    }),
    query: { enabled: tokens.length > 0, refetchInterval: POLL_MS },
  })

  const launches = useMemo<Launch[]>(() => {
    const out: Launch[] = []
    tokens.forEach((token, i) => {
      const r = (n: number) => detailQuery.data?.[i * CALLS_PER_TOKEN + n]?.result
      const curve = r(0) as
        | {
            creator: Address
            virtualUsdc: bigint
            virtualTokens: bigint
            realUsdc: bigint
            graduated: boolean
            pair: Address
            createdAt: bigint
            description: string
          }
        | undefined
      if (!curve) return
      out.push({
        token,
        name: (r(2) as string | undefined) ?? '',
        symbol: (r(3) as string | undefined) ?? '',
        creator: curve.creator,
        description: curve.description,
        virtualUsdc: curve.virtualUsdc,
        virtualTokens: curve.virtualTokens,
        realUsdc: curve.realUsdc,
        graduated: curve.graduated,
        pair: curve.pair,
        createdAt: Number(curve.createdAt),
        progressBps: Number(r(1) ?? 0n),
        balance: user ? ((r(4) as bigint | undefined) ?? 0n) : 0n,
      })
    })
    return out
  }, [tokens, detailQuery.data, user])

  const creatorFees = useReadContract({
    address: LAUNCHPAD_ADDRESS,
    abi: launchpadAbi,
    functionName: 'creatorFees',
    args: [user ?? '0x0000000000000000000000000000000000000000'],
    chainId: CHAIN_ID,
    query: { enabled: !!LAUNCHPAD_ADDRESS && !!user, refetchInterval: POLL_MS },
  })

  return {
    launches,
    total,
    hasMore: total > shown,
    isLoading: lenQuery.isLoading || addrQuery.isLoading || detailQuery.isLoading,
    creatorFees: (creatorFees.data) ?? 0n,
    configured: !!LAUNCHPAD_ADDRESS,
  }
}
