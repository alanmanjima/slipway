import { useQuery } from '@tanstack/react-query'
import { parseAbiItem, type Address, type Hash } from 'viem'
import { usePublicClient } from 'wagmi'
import { CHAIN_ID, LAUNCHPAD_ADDRESS, LAUNCHPAD_DEPLOY_TX } from '@/lib/contracts'
import { sleep, withBackoff } from '@/lib/logs'

const tradeEvent = parseAbiItem(
  'event Trade(address indexed token, address indexed trader, bool isBuy, uint256 usdcAmount, uint256 tokenAmount, uint256 fee, uint256 virtualUsdc, uint256 virtualTokens)',
)
const createdEvent = parseAbiItem('event TokenCreated(address indexed token, address indexed creator, string name, string symbol, address pair)')

/** The public RPC rejected 10,000-block ranges and accepted 1,000 when measured. */
const CHUNK = 1_000n
const MAX_CHUNKS = 3
const MAX_ROWS = 14

export interface ActivityRow {
  key: string
  kind: 'buy' | 'sell' | 'launch'
  token: Address
  who: Address
  usdcAmount?: bigint
  txHash: Hash
  blockNumber: bigint
}

/** Latest launches and trades across every coin, newest first. */
export function useActivity(enabled = true) {
  const client = usePublicClient({ chainId: CHAIN_ID })
  return useQuery<ActivityRow[]>({
    queryKey: ['launchpad-activity'],
    enabled: enabled && !!client && !!LAUNCHPAD_ADDRESS && !!LAUNCHPAD_DEPLOY_TX,
    refetchInterval: 60_000,
    staleTime: 30_000,
    queryFn: async () => {
      if (!client || !LAUNCHPAD_ADDRESS || !LAUNCHPAD_DEPLOY_TX) return []
      const [head, receipt] = await Promise.all([client.getBlockNumber(), client.getTransactionReceipt({ hash: LAUNCHPAD_DEPLOY_TX })])
      const floor = receipt.blockNumber
      const rows: ActivityRow[] = []
      let to = head
      try {
        for (let i = 0; i < MAX_CHUNKS && to >= floor && rows.length < MAX_ROWS; i++) {
          const from = to - CHUNK + 1n > floor ? to - CHUNK + 1n : floor
          const logs = await withBackoff(() => client.getLogs({ address: LAUNCHPAD_ADDRESS, events: [createdEvent, tradeEvent], fromBlock: from, toBlock: to }))
          for (const log of logs) {
            const key = `${log.transactionHash}-${log.logIndex}`
            if (log.eventName === 'Trade') {
              const a = log.args
              if (!a.token || !a.trader || a.isBuy === undefined) continue
              rows.push({ key, kind: a.isBuy ? 'buy' : 'sell', token: a.token, who: a.trader, usdcAmount: a.usdcAmount, txHash: log.transactionHash, blockNumber: log.blockNumber })
            } else if (log.args.token && log.args.creator) {
              rows.push({ key, kind: 'launch', token: log.args.token, who: log.args.creator, txHash: log.transactionHash, blockNumber: log.blockNumber })
            }
          }
          to = from - 1n
          await sleep(180)
        }
      } catch {
        // A rate-limited range ends the scan; show what was found.
      }
      return rows
        .sort((a, b) => (a.blockNumber === b.blockNumber ? b.key.localeCompare(a.key) : a.blockNumber < b.blockNumber ? 1 : -1))
        .slice(0, MAX_ROWS)
    },
  })
}
