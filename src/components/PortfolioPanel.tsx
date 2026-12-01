import { useMemo } from 'react'
import { ConnectKitButton } from 'connectkit'
import { Wallet } from 'lucide-react'
import { useAccount } from 'wagmi'
import { launchpadAbi } from '@/lib/abis'
import { LAUNCHPAD_ADDRESS, MEME_DECIMALS, USDC_ADDRESS } from '@/lib/contracts'
import { fmt, fmtCompact } from '@/lib/format'
import { useLaunches, type Launch } from '@/hooks/useLaunches'
import { usePools, type Pool } from '@/hooks/usePools'
import { useTx } from '@/hooks/useTx'
import { AnimatedNumber, Button, Empty, Identicon, ProgressBar, Skeleton, Stat, Surface, TokenIcon } from './ui'

const usd = (n: number) => `$${n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`

/** Value of a coin balance in raw USDC (6 decimals): curve price before graduation, pool price after. */
function coinValue(l: Launch, pools: Pool[]): bigint {
  if (l.balance === 0n) return 0n
  if (!l.graduated) return l.virtualTokens === 0n ? 0n : (l.balance * l.virtualUsdc) / l.virtualTokens
  const pool = pools.find((p) => p.address.toLowerCase() === l.pair.toLowerCase())
  if (!pool) return 0n
  const tokenIsZero = pool.token0.address.toLowerCase() === l.token.toLowerCase()
  const tokenReserve = tokenIsZero ? pool.reserve0 : pool.reserve1
  const usdcReserve = tokenIsZero ? pool.reserve1 : pool.reserve0
  return tokenReserve === 0n ? 0n : (l.balance * usdcReserve) / tokenReserve
}

/** Value of an LP position in raw USDC, only for pools that hold USDC. */
function lpValue(pool: Pool): bigint | undefined {
  if (pool.userLp === 0n || pool.totalSupply === 0n) return pool.userLp === 0n ? 0n : undefined
  const usdc = USDC_ADDRESS.toLowerCase()
  const side = pool.token0.address.toLowerCase() === usdc ? pool.reserve0 : pool.token1.address.toLowerCase() === usdc ? pool.reserve1 : undefined
  return side === undefined ? undefined : (side * 2n * pool.userLp) / pool.totalSupply
}

function SectionTitle({ children }: { children: string }) {
  return <h2 className="display mb-3 text-lg font-semibold">{children}</h2>
}

export function PortfolioPanel({
  onOpenCoin,
  onGoLaunchpad,
  onGoPools,
}: {
  onOpenCoin: (token: string) => void
  onGoLaunchpad: () => void
  onGoPools: () => void
}) {
  const { address: user } = useAccount()
  const { launches, creatorFees, isLoading } = useLaunches(100)
  const { pools } = usePools()
  const { run, phase } = useTx()

  const holdings = useMemo(
    () =>
      launches
        .filter((l) => l.balance > 0n)
        .map((l) => ({ launch: l, value: coinValue(l, pools) }))
        .sort((a, b) => (b.value > a.value ? 1 : b.value < a.value ? -1 : 0)),
    [launches, pools],
  )
  const positions = useMemo(() => pools.filter((p) => p.userLp > 0n).map((pool) => ({ pool, value: lpValue(pool) })), [pools])
  const created = useMemo(() => (user ? launches.filter((l) => l.creator.toLowerCase() === user.toLowerCase()) : []), [launches, user])

  const coinsValue = holdings.reduce((sum, h) => sum + h.value, 0n)
  const liquidityValue = positions.reduce((sum, p) => sum + (p.value ?? 0n), 0n)
  const total = coinsValue + liquidityValue + creatorFees

  const claim = () => {
    if (!LAUNCHPAD_ADDRESS) return
    const pad = LAUNCHPAD_ADDRESS
    void run(async (ctx) => {
      await ctx.write('Claim fees', { address: pad, abi: launchpadAbi, functionName: 'claimCreatorFees' })
    }, 'Fees claimed')
  }

  if (!user) {
    return (
      <div className="mx-auto max-w-md">
        <Empty
          icon={<Wallet className="size-5" />}
          title="Connect to see your portfolio"
          action={
            <ConnectKitButton.Custom>
              {({ show }) => (
                <Button onClick={show} className="px-6">
                  Connect wallet
                </Button>
              )}
            </ConnectKitButton.Custom>
          }
        />
      </div>
    )
  }

  const nothing = holdings.length === 0 && positions.length === 0 && created.length === 0 && creatorFees === 0n

  return (
    <div className="space-y-8">
      <h1 className="display text-3xl font-bold">Portfolio</h1>

      <Surface className="grid grid-cols-2 gap-4 p-4 md:grid-cols-4">
        <Stat label="Total value" value={<AnimatedNumber value={Number(total) / 1e6} format={usd} />} />
        <Stat label="Coins" value={<AnimatedNumber value={Number(coinsValue) / 1e6} format={usd} />} />
        <Stat label="Liquidity" value={<AnimatedNumber value={Number(liquidityValue) / 1e6} format={usd} />} />
        <div className="flex items-end justify-between gap-2">
          <Stat label="Creator fees" value={`$${fmt(creatorFees, 6, 2)}`} />
          {creatorFees > 0n && (
            <Button size="sm" variant="ghost" loading={phase !== 'idle'} onClick={claim}>
              Claim
            </Button>
          )}
        </div>
      </Surface>

      {isLoading && <Skeleton className="h-40" />}

      {!isLoading && nothing && (
        <Empty
          icon={<Wallet className="size-5" />}
          title="Nothing here yet"
          action={
            <div className="flex gap-2">
              <Button onClick={onGoLaunchpad}>Browse coins</Button>
              <Button variant="ghost" onClick={onGoPools}>
                View pools
              </Button>
            </div>
          }
        />
      )}

      {holdings.length > 0 && (
        <section>
          <SectionTitle>Coins</SectionTitle>
          <Surface className="divide-y divide-line">
            {holdings.map(({ launch: l, value }) => (
              <button key={l.token} onClick={() => onOpenCoin(l.token)} className="flex min-h-14 w-full items-center gap-3 px-4 py-3 text-left transition-colors hover:bg-white/[0.03]">
                <Identicon seed={l.token} size={36} />
                <div className="min-w-0 flex-1">
                  <div className="truncate font-semibold">{l.name}</div>
                  <div className="text-xs text-muted">
                    {fmtCompact(l.balance, MEME_DECIMALS)} {l.symbol}
                  </div>
                </div>
                <div className="num text-right font-semibold">${fmt(value, 6, 2)}</div>
              </button>
            ))}
          </Surface>
        </section>
      )}

      {positions.length > 0 && (
        <section>
          <SectionTitle>Liquidity</SectionTitle>
          <Surface className="divide-y divide-line">
            {positions.map(({ pool, value }) => (
              <button key={pool.address} onClick={onGoPools} className="flex min-h-14 w-full items-center gap-3 px-4 py-3 text-left transition-colors hover:bg-white/[0.03]">
                <div className="flex -space-x-2">
                  <TokenIcon symbol={pool.token0.symbol} address={pool.token0.address} size={28} />
                  <TokenIcon symbol={pool.token1.symbol} address={pool.token1.address} size={28} />
                </div>
                <div className="min-w-0 flex-1">
                  <div className="truncate font-semibold">
                    {pool.token0.symbol} / {pool.token1.symbol}
                  </div>
                  <div className="text-xs text-muted">
                    {pool.kind === 'stable' ? 'Stable' : 'Standard'} · {pool.feeBps / 100}%
                  </div>
                </div>
                <div className="num text-right font-semibold">{value === undefined ? '' : `$${fmt(value, 6, 2)}`}</div>
              </button>
            ))}
          </Surface>
        </section>
      )}

      {created.length > 0 && (
        <section>
          <SectionTitle>Your launches</SectionTitle>
          <Surface className="divide-y divide-line">
            {created.map((l) => (
              <button key={l.token} onClick={() => onOpenCoin(l.token)} className="flex min-h-14 w-full items-center gap-3 px-4 py-3 text-left transition-colors hover:bg-white/[0.03]">
                <Identicon seed={l.token} size={36} />
                <div className="min-w-0 flex-1">
                  <div className="truncate font-semibold">{l.name}</div>
                  <ProgressBar bps={l.progressBps} done={l.graduated} className="mt-1.5" />
                </div>
                <div className="text-right text-xs font-semibold text-muted">{l.graduated ? 'Graduated' : `${(l.progressBps / 100).toFixed(0)}%`}</div>
              </button>
            ))}
          </Surface>
        </section>
      )}
    </div>
  )
}
