import { useMemo, useState } from 'react'
import { erc20Abi, type Address } from 'viem'
import { ArrowDownUp, Droplets, Settings2, TriangleAlert } from 'lucide-react'
import { useAccount, useReadContract, useReadContracts } from 'wagmi'
import { routerAbi } from '@/lib/abis'
import { CHAIN_ID, ROUTER_ADDRESS } from '@/lib/contracts'
import { applySlippage, fmt, tryParse } from '@/lib/format'
import { findRoutes, poolTokens, type Route } from '@/lib/routes'
import { poolTvl, usePools, type Pool } from '@/hooks/usePools'
import { useTx } from '@/hooks/useTx'
import { AmountField, Button, Chip, Empty, Row, Skeleton, Surface, TokenIcon, TxLink } from './ui'
import { TokenMenu } from './TokenMenu'
import { TxButton } from './TxButton'

const SLIPPAGE_OPTIONS = [50, 100, 300] as const

const HIGH_IMPACT_PCT = 5

export function SwapCard({ onGoPools }: { onGoPools: () => void }) {
  const { address: user } = useAccount()
  const { pools, isLoading } = usePools()
  const live = useMemo(() => pools.filter((p) => p.reserve0 > 0n && p.reserve1 > 0n), [pools])
  const tokens = useMemo(() => poolTokens(live), [live])
  const [chosenIn, setIn] = useState<Address | undefined>()
  const [chosenOut, setOut] = useState<Address | undefined>()
  const [amount, setAmount] = useState('')
  const [slippage, setSlippage] = useState<number>(100)
  const [showSlippage, setShowSlippage] = useState(false)
  const [acked, setAcked] = useState('')
  const { run, phase, label, lastHash } = useTx()

  const tokenIn = tokens.find((t) => t.address === chosenIn) ?? tokens[0]
  const tokenOut = tokens.find((t) => t.address === chosenOut && t.address !== tokenIn?.address) ?? tokens.find((t) => t.address !== tokenIn?.address)
  const symbolOf = (a: Address) => tokens.find((t) => t.address.toLowerCase() === a.toLowerCase())?.symbol ?? '?'
  const amountIn = tokenIn ? tryParse(amount, tokenIn.decimals) : undefined

  const routes = useMemo(() => (tokenIn && tokenOut ? findRoutes(live, tokenIn.address, tokenOut.address) : []), [live, tokenIn, tokenOut])

  const balance = useReadContract({
    address: tokenIn?.address,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [user ?? '0x0000000000000000000000000000000000000000'],
    chainId: CHAIN_ID,
    query: { enabled: !!tokenIn && !!user, refetchInterval: 10_000 },
  })
  const quotes = useReadContracts({
    contracts: routes.map((r) => ({
      address: ROUTER_ADDRESS as Address,
      abi: routerAbi,
      functionName: 'getAmountsOut',
      args: [r.pairs, r.path, amountIn ?? 0n],
      chainId: CHAIN_ID,
    })),
    query: { enabled: !!ROUTER_ADDRESS && !!amountIn && routes.length > 0 },
  })

  const best = useMemo(() => {
    let pick: { route: Route; out: bigint } | undefined
    routes.forEach((route, i) => {
      const amounts = quotes.data?.[i]?.result as readonly bigint[] | undefined
      const out = amounts?.[amounts.length - 1]
      if (out !== undefined && (!pick || out > pick.out)) pick = { route, out }
    })
    return pick
  }, [routes, quotes.data])

  const amountOut = best?.out
  // Price impact compares the output with what the same route pays per unit at 1% of the size, so fees cancel out
  // and stable pools (whose price is not the reserve ratio) are measured correctly.
  const refIn = amountIn ? amountIn / 100n : 0n
  const refQuote = useReadContract({
    address: ROUTER_ADDRESS,
    abi: routerAbi,
    functionName: 'getAmountsOut',
    args: best && refIn > 0n ? [best.route.pairs, best.route.path, refIn] : undefined,
    chainId: CHAIN_ID,
    query: { enabled: !!ROUTER_ADDRESS && !!best && refIn >= 1_000n },
  })
  const refAmounts = refQuote.data
  const refOut = refAmounts?.[refAmounts.length - 1]
  const spot = refOut !== undefined && amountIn ? (refOut * amountIn) / refIn : 0n
  const impactPct = spot > 0n && amountOut !== undefined ? Math.max(0, (Number(spot - amountOut) / Number(spot)) * 100) : 0
  const needsAck = impactPct >= HIGH_IMPACT_PCT
  const ackKey = best ? `${best.route.pairs.join()}|${amount}` : ''
  const confirmed = !needsAck || acked === ackKey
  const bal = balance.data
  const insufficient = amountIn !== undefined && bal !== undefined && amountIn > bal
  const rate =
    amountIn && amountOut !== undefined && tokenIn && tokenOut
      ? Number(amountOut) / 10 ** tokenOut.decimals / (Number(amountIn) / 10 ** tokenIn.decimals)
      : undefined

  const flip = () => {
    setIn(tokenOut?.address)
    setOut(tokenIn?.address)
    setAmount('')
  }

  const doSwap = () => {
    if (!user || !best || !tokenIn || !amountIn || !ROUTER_ADDRESS || !confirmed) return
    const router = ROUTER_ADDRESS
    void run(async (ctx) => {
      await ctx.approve(tokenIn.address, router, amountIn)
      await ctx.write('Swap', {
        address: router,
        abi: routerAbi,
        functionName: 'swapExactIn',
        args: [best.route.pairs, best.route.path, amountIn, applySlippage(best.out, slippage), user, BigInt(Math.floor(Date.now() / 1000) + 1200)],
      })
      setAmount('')
    }, 'Swap complete')
  }

  if (isLoading) return <Skeleton className="mx-auto h-80 max-w-md" />
  if (live.length === 0) {
    return (
      <div className="mx-auto max-w-md">
        <Empty icon={<Droplets className="size-6" />} title="No liquidity yet" action={<Button onClick={onGoPools}>Create a pool</Button>} />
      </div>
    )
  }

  const hops = best?.route.pairs.map((p) => live.find((x) => x.address === p)?.kind)
  const noRoute = !!tokenIn && !!tokenOut && routes.length === 0

  const shelf = [...live].sort((a, b) => Number((poolTvl(b) ?? 0n) - (poolTvl(a) ?? 0n)))

  return (
    <div className="mx-auto grid max-w-4xl gap-6 lg:grid-cols-[minmax(0,28rem)_minmax(0,1fr)] lg:items-start lg:pt-[7vh]">
    <Surface className="w-full space-y-2 p-4">
      <div className="mb-1 flex items-center justify-between">
        <h1 className="display text-xl font-semibold">Swap</h1>
        <button
          onClick={() => setShowSlippage((s) => !s)}
          aria-expanded={showSlippage}
          className="inline-flex min-h-9 items-center gap-1.5 rounded-lg px-2 text-xs font-semibold text-muted hover:bg-white/10 hover:text-ink-2"
        >
          <Settings2 className="size-4" /> {slippage / 100}%
        </button>
      </div>
      {showSlippage && (
        <div className="flex items-center gap-2 pb-1">
          <span className="text-xs text-muted">Slippage</span>
          {SLIPPAGE_OPTIONS.map((s) => (
            <Chip key={s} active={slippage === s} onClick={() => setSlippage(s)}>
              {s / 100}%
            </Chip>
          ))}
        </div>
      )}

      <div className="relative space-y-1.5">
        <AmountField
          label="Pay"
          value={amount}
          onChange={setAmount}
          decimals={tokenIn?.decimals ?? 18}
          token={<TokenMenu label="Pay token" value={tokenIn} tokens={tokens} onChange={(a) => { setIn(a); setAmount('') }} />}
          balance={bal !== undefined && tokenIn ? fmt(bal, tokenIn.decimals, 4) : undefined}
          onMax={bal && tokenIn ? () => setAmount(fmt(bal, tokenIn.decimals, tokenIn.decimals).replace(/,/g, '')) : undefined}
        />
        <button
          onClick={flip}
          aria-label="Flip tokens"
          className="absolute left-1/2 top-1/2 z-10 flex size-10 -translate-x-1/2 -translate-y-1/2 items-center justify-center rounded-xl border-4 border-surface bg-raised hover:bg-white/10"
        >
          <ArrowDownUp className="size-4" />
        </button>
        <AmountField
          label="Receive"
          value={amountOut !== undefined && tokenOut ? fmt(amountOut, tokenOut.decimals, 6).replace(/,/g, '') : ''}
          decimals={tokenOut?.decimals ?? 18}
          token={<TokenMenu label="Receive token" value={tokenOut} tokens={tokens.filter((t) => t.address !== tokenIn?.address)} onChange={setOut} />}
          readOnly
        />
      </div>

      {noRoute && <p className="px-1 text-sm text-muted">No pool connects these two yet.</p>}
      {!noRoute && !!amountIn && !best && quotes.isFetched && <p className="px-1 text-sm text-muted">Amount too small, or not enough liquidity.</p>}

      {amountIn !== undefined && amountOut !== undefined && tokenIn && tokenOut && best && (
        <div className="space-y-1.5 px-1 pt-1">
          {rate !== undefined && <Row label="Rate" value={`1 ${tokenIn.symbol} = ${rate.toFixed(rate < 0.01 ? 6 : 4)} ${tokenOut.symbol}`} />}
          <Row
            label="Route"
            value={
              <span>
                {best.route.path.map(symbolOf).join(' → ')}
                {hops?.every((k) => k === 'stable') ? ' · stable' : ''}
              </span>
            }
          />
          <Row label="Impact" value={<span className={impactPct >= 3 ? 'text-down' : undefined}>{impactPct.toFixed(2)}%</span>} />
          <Row label="Minimum" value={`${fmt(applySlippage(amountOut, slippage), tokenOut.decimals, 6)} ${tokenOut.symbol}`} />
        </div>
      )}

      {needsAck && (
        <label className="flex cursor-pointer items-start gap-3 rounded-2xl border border-down/40 bg-down/10 p-3 text-sm text-down">
          <TriangleAlert className="mt-0.5 size-4 shrink-0" aria-hidden />
          <span className="flex-1">
            High price impact ({impactPct.toFixed(1)}%). You get far less than the market rate.
            <span className="mt-2 flex items-center gap-2 font-semibold">
              <input
                type="checkbox"
                className="size-4 accent-[#ef7b88]"
                checked={acked === ackKey}
                onChange={(e) => setAcked(e.target.checked ? ackKey : '')}
              />
              Swap anyway
            </span>
          </span>
        </label>
      )}

      <div className="pt-2">
        <TxButton
          label={insufficient ? 'Not enough balance' : amountIn ? 'Swap' : 'Enter amount'}
          onClick={doSwap}
          disabled={!amountIn || !best || insufficient || !confirmed}
          phase={phase}
          stepLabel={label}
        />
      </div>
      <div className="text-center">
        <TxLink hash={lastHash} />
      </div>
    </Surface>
    <aside className="hidden lg:block">
      <h2 className="display mb-3 text-sm font-semibold text-muted">Liquid pools</h2>
      <div className="space-y-2">
        {shelf.map((p) => (
          <PoolShelfRow
            key={p.address}
            pool={p}
            onPick={() => {
              setIn(p.token0.address)
              setOut(p.token1.address)
              setAmount('')
            }}
          />
        ))}
      </div>
    </aside>
    </div>
  )
}

function PoolShelfRow({ pool, onPick }: { pool: Pool; onPick: () => void }) {
  const tvl = poolTvl(pool)
  return (
    <button
      onClick={onPick}
      className="flex w-full items-center gap-3 rounded-2xl border border-line bg-surface p-3 text-left transition hover:border-white/20 hover:bg-raised/60"
    >
      <span className="flex -space-x-2">
        <TokenIcon symbol={pool.token0.symbol} address={pool.token0.address} size={28} />
        <TokenIcon symbol={pool.token1.symbol} address={pool.token1.address} size={28} />
      </span>
      <span className="min-w-0 flex-1">
        <span className="display block truncate text-sm font-semibold">
          {pool.token0.symbol} / {pool.token1.symbol}
        </span>
        <span className="text-xs text-muted">
          {pool.feeBps / 100}%{pool.kind === 'stable' ? ' · Stable' : ''}
        </span>
      </span>
      <span className="num text-sm font-semibold text-ink-2">{tvl !== undefined ? `$${fmt(tvl, 6, 2)}` : ''}</span>
    </button>
  )
}
