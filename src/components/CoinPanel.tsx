import { useEffect, useState } from 'react'
import { erc20Abi } from 'viem'
import { ArrowDownRight, ArrowUpRight, Copy, ExternalLink, TriangleAlert } from 'lucide-react'
import { toast } from 'sonner'
import { useAccount, useReadContract } from 'wagmi'
import { launchpadAbi } from '@/lib/abis'
import { CHAIN_ID, LAUNCHPAD_ADDRESS, MEME_DECIMALS, USDC_ADDRESS } from '@/lib/contracts'
import { applySlippage, fmt, shortAddr, tryParse } from '@/lib/format'
import { buildShareLink } from '@/lib/share'
import { buildAddressExplorerUrl, buildTxExplorerUrl } from '@/onchain-facts'
import { formatUsdc } from '@/onchain-money'
import { marketCapRaw, type Launch } from '@/hooks/useLaunches'
import { TRADE_CHUNKS_STEP, useTrades } from '@/hooks/useTrades'
import { useTx } from '@/hooks/useTx'
import { AmountField, AnimatedNumber, Button, Chip, Identicon, Modal, ProgressBar, Row, Segmented, Surface, TxLink } from './ui'
import { TxButton } from './TxButton'
import { CurveChart } from './CurveChart'

const SLIPPAGE_BPS = 200
export function CoinPanel({ launch, warnings = [], target, onClose, onGoSwap }: { launch: Launch | undefined; warnings?: string[]; target: bigint | undefined; onClose: () => void; onGoSwap: () => void }) {
  return (
    <Modal
      open={!!launch}
      onClose={onClose}
      size="xl"
      title={
        launch && (
          <span className="flex items-center gap-3">
            <Identicon seed={launch.token} size={30} className="rounded-lg" />
            <span className="truncate">{launch.name}</span>
            <span className="mono text-sm font-normal text-muted">${launch.symbol}</span>
          </span>
        )
      }
    >
      {launch && <CoinBody launch={launch} warnings={warnings} target={target} onGoSwap={onGoSwap} />}
    </Modal>
  )
}

function CoinBody({ launch, warnings, target, onGoSwap }: { launch: Launch; warnings: string[]; target: bigint | undefined; onGoSwap: () => void }) {
  const [depth, setDepth] = useState(TRADE_CHUNKS_STEP)
  const { data, isLoading, isFetching } = useTrades(launch.token, launch.createdAt, depth)
  const trades = data?.trades ?? []
  const start = target ? Number(target / 4n) / 1e6 : undefined
  const now = Number(marketCapRaw(launch)) / 1e6
  const change = start && data?.complete ? (now / start - 1) * 100 : undefined
  const latest = [...trades].reverse().slice(0, 8)
  const [link, setLink] = useState<string | undefined>()

  useEffect(() => {
    let live = true
    void buildShareLink(`/?coin=${launch.token}`).then((url) => live && setLink(url))
    return () => {
      live = false
    }
  }, [launch.token])

  const copy = () => {
    if (!link) return
    void navigator.clipboard.writeText(link).then(
      () => toast.success('Link copied'),
      () => toast.error('Could not copy the link'),
    )
  }

  const copyAddress = () => {
    void navigator.clipboard.writeText(launch.token).then(
      () => toast.success('Address copied'),
      () => toast.error('Could not copy the address'),
    )
  }

  return (
    <div className="grid gap-6 lg:grid-cols-5 lg:grid-rows-[auto_1fr]">
      <div className="space-y-5 lg:col-span-3">
        <div className="flex flex-wrap items-end justify-between gap-3">
          <div>
            <div className="text-xs text-muted">Market cap</div>
            <div className="display num text-4xl font-bold">
              <AnimatedNumber value={now} format={(n) => `$${n.toFixed(n >= 100 ? 0 : 2)}`} />
            </div>
          </div>
          {change !== undefined && (
            <span className={`num inline-flex items-center gap-1 rounded-lg px-2 py-1 text-sm font-semibold ${change >= 0 ? 'bg-up/15 text-up' : 'bg-down/15 text-down'}`}>
              {change >= 0 ? <ArrowUpRight className="size-4" /> : <ArrowDownRight className="size-4" />}
              {Math.abs(change).toFixed(1)}%
            </span>
          )}
        </div>

        <CurveChart target={target} virtualUsdc={launch.virtualUsdc} graduated={launch.graduated} trades={trades} />

        <div>
          <div className="mb-1.5 flex justify-between text-xs">
            <span className="text-muted">{launch.graduated ? 'Graduated' : 'To graduation'}</span>
            <span className="num text-ink-2">
              {launch.graduated ? '100%' : `${(launch.progressBps / 100).toFixed(1)}%`}
              {target && !launch.graduated ? ` · $${fmt(launch.realUsdc, 6, 2)} of $${formatUsdc(target)}` : ''}
            </span>
          </div>
          <ProgressBar bps={launch.graduated ? 10000 : launch.progressBps} done={launch.graduated} className="h-2" />
        </div>
      </div>

      <div className="space-y-4 lg:col-span-2 lg:row-span-2">
        {launch.graduated ? (
          <Surface className="space-y-3 bg-raised/40 p-4">
            <div className="display text-lg font-semibold">Trading in the pool</div>
            <Button onClick={onGoSwap} className="w-full">
              Open swap
            </Button>
            <a href={buildAddressExplorerUrl(CHAIN_ID, launch.pair)} target="_blank" rel="noreferrer" className="flex items-center justify-center gap-1 text-xs font-semibold text-accent hover:underline">
              View pool <ExternalLink className="size-3" />
            </a>
          </Surface>
        ) : (
          <TradeBox launch={launch} />
        )}

        {warnings.length > 0 && (
          <div role="note" className="flex items-start gap-2 rounded-2xl border border-[#e8b84f]/40 bg-[#e8b84f]/10 p-3 text-sm text-[#e8b84f]">
            <TriangleAlert className="mt-0.5 size-4 shrink-0" aria-hidden />
            <div>
              {warnings.map((w) => (
                <p key={w}>{w}</p>
              ))}
              <p className="mt-1 text-xs opacity-80">Anyone can launch a coin with any name. Check the contract address before you trade.</p>
            </div>
          </div>
        )}

        {launch.description && <p className="line-clamp-4 break-words text-sm text-ink-2">{launch.description}</p>}

        <div className="space-y-2 rounded-2xl border border-line p-4">
          <Row label="Creator" value={<span className="mono">{shortAddr(launch.creator)}</span>} />
          <Row label="Supply" value="1,000,000,000" />
          <Row
            label="Contract"
            value={
              <a href={buildAddressExplorerUrl(CHAIN_ID, launch.token)} target="_blank" rel="noreferrer" className="mono inline-flex items-center gap-1 text-accent hover:underline">
                {shortAddr(launch.token)} <ExternalLink className="size-3" />
              </a>
            }
          />
          <div className="mt-1 grid grid-cols-2 gap-2">
            <Button variant="ghost" size="sm" onClick={copyAddress}>
              <Copy className="size-3.5" /> Copy address
            </Button>
            <Button variant="ghost" size="sm" onClick={copy} disabled={!link}>
              <Copy className="size-3.5" /> Copy link
            </Button>
          </div>
        </div>
      </div>

      <div className="lg:col-span-3">
        <div>
            <h3 className="display mb-2 text-sm font-semibold text-muted">Trades</h3>
            {isLoading && <div className="h-16 animate-pulse rounded-xl bg-white/5" />}
            {!isLoading && latest.length === 0 && <p className="text-sm text-muted">None yet.</p>}
          {data && !data.complete && (
            <Button variant="ghost" size="sm" loading={isFetching} onClick={() => setDepth((d) => d + TRADE_CHUNKS_STEP)} className="mt-3 w-full">
              Look further back
            </Button>
          )}
            <ul className="divide-y divide-line">
              {latest.map((t) => (
                <li key={t.key} className="num flex items-center gap-3 py-2 text-[13px]">
                  <span className={`w-9 font-semibold ${t.isBuy ? 'text-up' : 'text-down'}`}>{t.isBuy ? 'Buy' : 'Sell'}</span>
                  <span className="mono w-24 text-muted">{shortAddr(t.trader)}</span>
                  <span className="flex-1 text-right text-ink-2">${fmt(t.usdcAmount, 6, 2)}</span>
                  <span className="hidden w-32 text-right text-muted sm:block">
                    {fmt(t.tokenAmount, MEME_DECIMALS, 0)} {launch.symbol}
                  </span>
                  <a href={buildTxExplorerUrl(CHAIN_ID, t.txHash)} target="_blank" rel="noreferrer" aria-label="View transaction" className="text-muted hover:text-accent">
                    <ExternalLink className="size-3.5" />
                  </a>
                </li>
              ))}
            </ul>
          </div>
      </div>
    </div>
  )
}

function TradeBox({ launch }: { launch: Launch }) {
  const { address: user } = useAccount()
  const [mode, setMode] = useState<'buy' | 'sell'>('buy')
  const [amount, setAmount] = useState('')
  const { run, phase, label, lastHash } = useTx()
  const buying = mode === 'buy'

  const usdcBalance = useReadContract({
    address: USDC_ADDRESS,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [user ?? '0x0000000000000000000000000000000000000000'],
    chainId: CHAIN_ID,
    query: { enabled: !!user, refetchInterval: 10_000 },
  })
  const usdcBal = usdcBalance.data

  const parsed = tryParse(amount, buying ? 6 : MEME_DECIMALS)
  const buyQuote = useReadContract({
    address: LAUNCHPAD_ADDRESS,
    abi: launchpadAbi,
    functionName: 'quoteBuy',
    args: parsed ? [launch.token, parsed] : undefined,
    chainId: CHAIN_ID,
    query: { enabled: !!LAUNCHPAD_ADDRESS && buying && !!parsed, retry: false },
  })
  const sellQuote = useReadContract({
    address: LAUNCHPAD_ADDRESS,
    abi: launchpadAbi,
    functionName: 'quoteSell',
    args: parsed ? [launch.token, parsed] : undefined,
    chainId: CHAIN_ID,
    query: { enabled: !!LAUNCHPAD_ADDRESS && !buying && !!parsed, retry: false },
  })
  const bq = buyQuote.data
  const sq = sellQuote.data
  const quoted = buying ? bq !== undefined : sq !== undefined
  const balance = buying ? usdcBal : launch.balance
  const insufficient = parsed !== undefined && balance !== undefined && (buying ? (bq ? bq[2] : parsed) > balance : parsed > balance)

  const setMax = (pct: number) => setAmount(fmt((launch.balance * BigInt(pct)) / 100n, MEME_DECIMALS, MEME_DECIMALS).replace(/,/g, ''))

  const submit = () => {
    if (!parsed || !LAUNCHPAD_ADDRESS) return
    const pad = LAUNCHPAD_ADDRESS
    if (buying && bq) {
      void run(async (ctx) => {
        await ctx.approve(USDC_ADDRESS, pad, bq[2])
        await ctx.write('Buy', { address: pad, abi: launchpadAbi, functionName: 'buy', args: [launch.token, parsed, applySlippage(bq[0], SLIPPAGE_BPS)] })
        setAmount('')
      }, 'Bought')
    } else if (!buying && sq) {
      void run(async (ctx) => {
        await ctx.approve(launch.token, pad, parsed)
        await ctx.write('Sell', { address: pad, abi: launchpadAbi, functionName: 'sell', args: [launch.token, parsed, applySlippage(sq[0], SLIPPAGE_BPS)] })
        setAmount('')
      }, 'Sold')
    }
  }

  return (
    <Surface className="space-y-3 bg-raised/40 p-4">
      <Segmented
        label="Trade side"
        value={mode}
        onChange={(m) => {
          setMode(m)
          setAmount('')
        }}
        tone={(id) => (id === 'buy' ? 'up' : 'down')}
        items={[
          { id: 'buy', label: 'Buy' },
          { id: 'sell', label: 'Sell' },
        ]}
      />
      <AmountField
        label={buying ? 'Pay' : 'Sell'}
        value={amount}
        onChange={setAmount}
        decimals={buying ? 6 : MEME_DECIMALS}
        token={<span className="rounded-lg bg-bg/70 px-2.5 py-1 text-sm font-semibold">{buying ? 'USDC' : launch.symbol}</span>}
        balance={balance !== undefined ? fmt(balance, buying ? 6 : MEME_DECIMALS, buying ? 2 : 0) : undefined}
        onMax={buying ? (usdcBal ? () => setAmount(formatUsdc(usdcBal)) : undefined) : launch.balance > 0n ? () => setMax(100) : undefined}
      />
      <div className="flex flex-wrap gap-2">
        {buying
          ? ['1', '5', '10', '25'].map((v) => (
              <Chip key={v} active={amount === v} onClick={() => setAmount(v)}>
                ${v}
              </Chip>
            ))
          : [25, 50, 75].map((p) => (
              <Chip key={p} onClick={() => setMax(p)}>
                {p}%
              </Chip>
            ))}
      </div>

      <div className="min-h-[3.25rem] space-y-1">
        {quoted && (
          <>
            <div className="flex items-baseline justify-between">
              <span className="text-xs text-muted">You get</span>
              <span className="display num text-xl font-semibold">
                {buying && bq ? `${fmt(bq[0], MEME_DECIMALS, 0)} ${launch.symbol}` : sq ? `$${fmt(sq[0], 6, 2)}` : ''}
              </span>
            </div>
            {buying && bq && parsed !== undefined && bq[2] < parsed && <Row label="Charged (finishes the curve)" value={`$${fmt(bq[2], 6, 2)}`} />}
          </>
        )}
        {parsed !== undefined && !quoted && (buying ? buyQuote.isError : sellQuote.isError) && <p className="text-xs text-down">Amount not available on the curve.</p>}
      </div>

      <TxButton
        label={insufficient ? 'Not enough balance' : parsed ? `${buying ? 'Buy' : 'Sell'} $${launch.symbol}` : 'Enter amount'}
        variant={buying ? 'buy' : 'sell'}
        onClick={submit}
        disabled={!quoted || insufficient}
        phase={phase}
        stepLabel={label}
      />
      <div className="text-center">
        <TxLink hash={lastHash} />
      </div>
    </Surface>
  )
}
