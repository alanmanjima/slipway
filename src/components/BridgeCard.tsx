import { useRef, useState } from 'react'
import { erc20Abi, type Chain, type EIP1193Provider } from 'viem'
import { arbitrum, arbitrumSepolia, base, baseSepolia, mainnet as ethereum, sepolia } from 'viem/chains'
import { ArrowRight, ExternalLink } from 'lucide-react'
import { NetworkArbitrumOne, NetworkArc, NetworkBase, NetworkEthereum } from '@web3icons/react'
import clsx from 'clsx'
import { useAccount, useReadContract, useReadContracts, useSwitchChain } from 'wagmi'
import { useQueryClient } from '@tanstack/react-query'
import { toast } from 'sonner'
import { createViemAdapterFromProvider } from '@circle-fin/adapter-viem-v2'
import { AppKit, type BridgeResult } from '@circle-fin/app-kit'
import { getUsdc } from '@/onchain-facts'
import { formatUsdc } from '@/onchain-money'
import { withAddChainFallback } from '@/lib/walletProvider'
import { fmt, tryParse } from '@/lib/format'
import { USDC_ADDRESS } from '@/lib/contracts'
import { ARC_CHAIN, IS_MAINNET, KIT_ARC_CHAIN, NETWORK_LABEL } from '@/lib/network'
import { AmountField, Button, Surface, TokenIcon } from './ui'
import { TxButton } from './TxButton'
import type { TxPhase } from '@/hooks/useTx'

const appKit = new AppKit()
const TESTNET_SOURCES = [
  { chain: sepolia, kit: 'Ethereum_Sepolia', short: 'Ethereum', Icon: NetworkEthereum },
  { chain: baseSepolia, kit: 'Base_Sepolia', short: 'Base', Icon: NetworkBase },
  { chain: arbitrumSepolia, kit: 'Arbitrum_Sepolia', short: 'Arbitrum', Icon: NetworkArbitrumOne },
] as const

const MAINNET_SOURCES = [
  { chain: ethereum, kit: 'Ethereum', short: 'Ethereum', Icon: NetworkEthereum },
  { chain: base, kit: 'Base', short: 'Base', Icon: NetworkBase },
  { chain: arbitrum, kit: 'Arbitrum', short: 'Arbitrum', Icon: NetworkArbitrumOne },
] as const

const SOURCES = IS_MAINNET ? MAINNET_SOURCES : TESTNET_SOURCES
const supportedChains: readonly Chain[] = [ARC_CHAIN, ...SOURCES.map((x) => x.chain)]

type Source = (typeof SOURCES)[number]

function bridgeError(error: unknown): string | undefined {
  const e = error as { code?: number; message?: string } | undefined
  const message = (e?.message ?? '').toLowerCase()
  if (e?.code === 4001 || message.includes('user rejected') || message.includes('user denied')) return undefined
  if (message.includes('insufficient')) return 'Insufficient balance on the source chain for the amount or gas.'
  return 'The bridge could not start. Check your balance on the source chain and try again.'
}

export function BridgeCard() {
  const { address, connector, chainId, isConnected } = useAccount()
  const { switchChainAsync } = useSwitchChain()
  const queryClient = useQueryClient()
  const [source, setSource] = useState<Source>(SOURCES[1])
  const [amount, setAmount] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<BridgeResult | undefined>()
  const adapterRef = useRef<Awaited<ReturnType<typeof createViemAdapterFromProvider>> | undefined>(undefined)

  const usdc = getUsdc(source.chain.id)
  const balance = useReadContract({
    address: usdc?.address as `0x${string}` | undefined,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [address ?? '0x0000000000000000000000000000000000000000'],
    chainId: source.chain.id,
    query: { enabled: !!usdc && !!address, refetchInterval: 15_000 },
  })
  const bal = balance.data
  const raw = tryParse(amount, 6)
  const insufficient = raw !== undefined && bal !== undefined && raw > bal

  const bridge = async () => {
    if (!connector || !address || !raw) return
    setBusy(true)
    setResult(undefined)
    try {
      if (chainId !== source.chain.id) await switchChainAsync({ chainId: source.chain.id })
      const provider = (await connector.getProvider()) as EIP1193Provider
      const adapter = await createViemAdapterFromProvider({ provider: withAddChainFallback(provider, supportedChains) })
      adapterRef.current = adapter
      const res = await appKit.bridge({
        from: { adapter, chain: source.kit },
        // Circle's forwarding service submits the mint, so the wallet needs no gas on Arc.
        to: { adapter, chain: KIT_ARC_CHAIN, useForwarder: true },
        amount: formatUsdc(raw),
      })
      setResult(res)
      if (res.state === 'success') {
        toast.success(`USDC arrived on ${NETWORK_LABEL}`)
        setAmount('')
        await queryClient.invalidateQueries()
      } else {
        toast.error('The bridge did not finish. Review the steps below.')
      }
    } catch (error) {
      const message = bridgeError(error)
      if (message) toast.error(message)
    } finally {
      setBusy(false)
    }
  }

  const retry = async () => {
    const adapter = adapterRef.current
    if (!result || !adapter) return
    setBusy(true)
    try {
      const res = await appKit.retryBridge(result, { from: adapter, to: adapter })
      setResult(res)
      if (res.state === 'success') {
        toast.success(`USDC arrived on ${NETWORK_LABEL}`)
        await queryClient.invalidateQueries()
      } else {
        toast.error('Still not finished. Try again in a moment.')
      }
    } catch (error) {
      const message = bridgeError(error)
      if (message) toast.error(message)
    } finally {
      setBusy(false)
    }
  }

  const phase: TxPhase = busy ? 'confirming' : 'idle'

  return (
    <div className="mx-auto grid max-w-4xl gap-6 lg:grid-cols-[minmax(0,28rem)_minmax(0,1fr)] lg:items-start lg:pt-[7vh]">
    <Surface className="w-full space-y-4 p-4">
      <h1 className="display text-xl font-semibold">Bridge</h1>

      <div className="flex items-center gap-2">
        <div className="grid flex-1 grid-cols-3 gap-1 rounded-xl bg-bg/60 p-1" role="group" aria-label="Source chain">
          {SOURCES.map((s) => (
            <button
              key={s.kit}
              onClick={() => setSource(s)}
              aria-pressed={source.kit === s.kit}
              className={clsx(
                'flex min-h-11 flex-col items-center justify-center gap-0.5 rounded-lg text-[11px] font-semibold transition-colors',
                source.kit === s.kit ? 'bg-raised text-ink' : 'text-muted hover:text-ink-2',
              )}
            >
              <s.Icon variant="branded" size={18} />
              {s.short}
            </button>
          ))}
        </div>
        <ArrowRight className="size-4 shrink-0 text-muted" />
        <div className="flex min-h-11 items-center gap-2 rounded-xl bg-raised px-3 text-sm font-semibold">
          <NetworkArc variant="branded" size={18} />
          Arc
        </div>
      </div>

      <AmountField
        label={`Send from ${source.short}`}
        value={amount}
        onChange={setAmount}
        decimals={6}
        token={
          <span className="inline-flex min-h-10 shrink-0 items-center gap-2 rounded-xl bg-raised px-2.5 text-sm font-semibold">
            <TokenIcon symbol="USDC" address={USDC_ADDRESS} size={22} />
            USDC
          </span>
        }
        balance={bal !== undefined ? fmt(bal, 6, 2) : undefined}
        onMax={bal ? () => setAmount(formatUsdc(bal)) : undefined}
      />

      <p className="px-1 text-xs text-muted">No gas needed on Arc. Circle's forwarding service charges a small fee.</p>

      {!usdc && <p className="text-sm text-down">USDC is not available on this chain.</p>}

      <TxButton
        label={insufficient ? 'Not enough USDC' : raw ? 'Bridge to Arc' : 'Enter amount'}
        onClick={() => void bridge()}
        disabled={!isConnected || !raw || insufficient || !usdc}
        phase={phase}
        stepLabel="bridging"
      />
      {busy && <p className="text-center text-xs text-muted">Approve each wallet prompt and keep this tab open.</p>}

      {result && (
        <div className="space-y-1.5 rounded-xl border border-line p-3">
          <div className={clsx('text-sm font-semibold', result.state === 'success' ? 'text-up' : 'text-down')}>{result.state === 'success' ? 'Bridge complete' : 'Bridge did not finish'}</div>
          {result.steps.map((step) => (
            <div key={step.name} className="flex items-center justify-between text-xs">
              <span className="capitalize text-ink-2">{step.name}</span>
              <span className="flex items-center gap-2">
                <span className={step.state === 'success' ? 'text-up' : step.state === 'error' ? 'text-down' : 'text-muted'}>{step.state}</span>
                {step.explorerUrl && (
                  <a href={step.explorerUrl} target="_blank" rel="noreferrer" aria-label={`${step.name} transaction`} className="text-accent">
                    <ExternalLink className="size-3" />
                  </a>
                )}
              </span>
            </div>
          ))}
          {result.state !== 'success' && (
            <Button variant="ghost" size="sm" loading={busy} onClick={() => void retry()} className="mt-2 w-full">
              Resume bridge
            </Button>
          )}
        </div>
      )}
    </Surface>
    <aside className="hidden lg:block">
      <BalancesPanel />
    </aside>
    </div>
  )
}

const BALANCE_CHAINS = [
  { id: ARC_CHAIN.id, name: NETWORK_LABEL, Icon: NetworkArc },
  ...SOURCES.map((x) => ({ id: x.chain.id, name: IS_MAINNET ? x.short : `${x.short} Sepolia`, Icon: x.Icon })),
]

/** Your USDC on every chain the bridge touches. */
function BalancesPanel() {
  const { address } = useAccount()
  const reads = useReadContracts({
    contracts: BALANCE_CHAINS.map((c) => ({
      address: (getUsdc(c.id)?.address ?? USDC_ADDRESS) as `0x${string}`,
      abi: erc20Abi,
      functionName: 'balanceOf',
      args: [address ?? '0x0000000000000000000000000000000000000000'],
      chainId: c.id,
    })),
    query: { enabled: !!address, refetchInterval: 20_000 },
  })
  return (
    <div>
      <h2 className="display mb-3 text-sm font-semibold text-muted">Your USDC</h2>
      <div className="space-y-2">
        {BALANCE_CHAINS.map((c, i) => {
          const value = reads.data?.[i]?.result as bigint | undefined
          return (
            <div key={c.id} className="flex items-center gap-3 rounded-2xl border border-line bg-surface p-3">
              <c.Icon variant="branded" size={28} />
              <span className="flex-1 text-sm font-semibold">{c.name}</span>
              <span className="num text-sm font-semibold text-ink-2">{address ? (value !== undefined ? `$${fmt(value, 6, 2)}` : '...') : '-'}</span>
            </div>
          )
        })}
      </div>
    </div>
  )
}
