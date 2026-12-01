import { keepPreviousData, useQuery } from '@tanstack/react-query'
import { parseAbiItem, type Address, type Hash } from 'viem'
import { usePublicClient } from 'wagmi'
import { CHAIN_ID, LAUNCHPAD_ADDRESS, LAUNCHPAD_DEPLOY_TX } from '@/lib/contracts'
import { estimateBlockAt, sleep, withBackoff } from '@/lib/logs'

const tradeEvent = parseAbiItem(
  'event Trade(address indexed token, address indexed trader, bool isBuy, uint256 usdcAmount, uint256 tokenAmount, uint256 fee, uint256 virtualUsdc, uint256 virtualTokens)',
)

/** The public RPC rejects eth_getLogs ranges of 10,000 blocks (measured) and accepts 1,000. */
const CHUNK = 1_000n
const MAX_TRADES = 100

export interface TradeRow {
  key: string
  isBuy: boolean
  trader: Address
  usdcAmount: bigint
  tokenAmount: bigint
  virtualUsdc: bigint
  virtualTokens: bigint
  txHash: Hash
  blockNumber: bigint
}

export interface TradesResult {
  trades: TradeRow[]
  /** True when the scan reached the launchpad's deployment block. */
  complete: boolean
}

export const TRADE_CHUNKS_STEP = 12

/** Recent trades for one launchpad coin, scanned backwards from the chain head; raise `chunks` to reach further back. */
export function useTrades(token: Address | undefined, createdAt: number | undefined, chunks = TRADE_CHUNKS_STEP) {
  const client = usePublicClient({ chainId: CHAIN_ID })
  return useQuery<TradesResult>({
    queryKey: ['launchpad-trades', token, createdAt, chunks],
    placeholderData: keepPreviousData,
    enabled: !!client && !!token && !!LAUNCHPAD_ADDRESS && !!LAUNCHPAD_DEPLOY_TX,
    refetchInterval: 20_000,
    staleTime: 10_000,
    queryFn: async () => {
      if (!client || !token || !LAUNCHPAD_ADDRESS || !LAUNCHPAD_DEPLOY_TX) return { trades: [], complete: false }
      const [head, receipt] = await Promise.all([client.getBlockNumber(), client.getTransactionReceipt({ hash: LAUNCHPAD_DEPLOY_TX })])
      const deployBlock = receipt.blockNumber
      // Nothing for this coin can exist before it was created, so start near its creation block.
      const created = createdAt ? await estimateBlockAt(client, head, createdAt) : undefined
      const floor = created !== undefined && created > deployBlock ? created : deployBlock
      const rows: TradeRow[] = []
      const cacheKey = `slipway:trades:${CHAIN_ID}:${LAUNCHPAD_ADDRESS}:${token}`
      let to = head
      let scanned = 0
      try {
        while (to >= floor && scanned < chunks && rows.length < MAX_TRADES) {
          const from = to - CHUNK + 1n > floor ? to - CHUNK + 1n : floor
          const logs = await withBackoff(() => client.getLogs({ address: LAUNCHPAD_ADDRESS, event: tradeEvent, args: { token }, fromBlock: from, toBlock: to }))
          for (const log of logs) {
            const a = log.args
            if (a.trader === undefined || a.isBuy === undefined || a.usdcAmount === undefined || a.tokenAmount === undefined) continue
            if (a.virtualUsdc === undefined || a.virtualTokens === undefined) continue
            rows.push({
              key: `${log.transactionHash}-${log.logIndex}`,
              isBuy: a.isBuy,
              trader: a.trader,
              usdcAmount: a.usdcAmount,
              tokenAmount: a.tokenAmount,
              virtualUsdc: a.virtualUsdc,
              virtualTokens: a.virtualTokens,
              txHash: log.transactionHash,
              blockNumber: log.blockNumber,
            })
          }
          to = from - 1n
          await sleep(180)
          scanned += 1
        }
      } catch {
        // A rate-limited or rejected range ends the scan; show what was found so far.
        return { trades: mergeCached(cacheKey, rows), complete: false }
      }
      return { trades: mergeCached(cacheKey, rows), complete: to < floor }
    },
  })
}

function sortTrades(rows: TradeRow[]): TradeRow[] {
  return [...rows].sort((a, b) => (a.blockNumber === b.blockNumber ? a.key.localeCompare(b.key) : a.blockNumber < b.blockNumber ? -1 : 1))
}

type StoredTrade = Omit<TradeRow, 'usdcAmount' | 'tokenAmount' | 'virtualUsdc' | 'virtualTokens' | 'blockNumber'> & {
  usdcAmount: string
  tokenAmount: string
  virtualUsdc: string
  virtualTokens: string
  blockNumber: string
}

const MAX_CACHED = 200

/** Trades already seen in this browser stay visible even after they fall outside the scanned block window. */
function mergeCached(cacheKey: string, fresh: TradeRow[]): TradeRow[] {
  const byKey = new Map<string, TradeRow>()
  try {
    const raw = typeof localStorage === 'undefined' ? null : localStorage.getItem(cacheKey)
    if (raw) {
      for (const t of JSON.parse(raw) as StoredTrade[]) {
        byKey.set(t.key, {
          ...t,
          usdcAmount: BigInt(t.usdcAmount),
          tokenAmount: BigInt(t.tokenAmount),
          virtualUsdc: BigInt(t.virtualUsdc),
          virtualTokens: BigInt(t.virtualTokens),
          blockNumber: BigInt(t.blockNumber),
        })
      }
    }
  } catch {
    // An unreadable cache is ignored.
  }
  for (const t of fresh) byKey.set(t.key, t)
  const merged = sortTrades([...byKey.values()])
  try {
    if (typeof localStorage !== 'undefined') {
      const stored: StoredTrade[] = merged.slice(-MAX_CACHED).map((t) => ({
        ...t,
        usdcAmount: t.usdcAmount.toString(),
        tokenAmount: t.tokenAmount.toString(),
        virtualUsdc: t.virtualUsdc.toString(),
        virtualTokens: t.virtualTokens.toString(),
        blockNumber: t.blockNumber.toString(),
      }))
      localStorage.setItem(cacheKey, JSON.stringify(stored))
    }
  } catch {
    // Storage can be full or blocked; the in-memory result is still correct.
  }
  return merged
}
