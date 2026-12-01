import { useMemo, useState } from 'react'
import { Droplets, Plus } from 'lucide-react'
import { poolTvl, usePools, type Pool } from '@/hooks/usePools'
import { useLaunches } from '@/hooks/useLaunches'
import { fmt } from '@/lib/format'
import { Button, Empty, Skeleton, Stat, Surface, TokenIcon } from './ui'
import { CreatePoolSheet } from './CreatePoolSheet'
import { LiquiditySheet } from './LiquiditySheet'

function PoolRow({ pool, onOpen }: { pool: Pool; onOpen: () => void }) {
  const tvl = poolTvl(pool)
  const mine = tvl !== undefined && pool.totalSupply > 0n && pool.userLp > 0n ? (tvl * pool.userLp) / pool.totalSupply : undefined
  return (
    <button
      onClick={onOpen}
      className="grid w-full grid-cols-2 items-center gap-x-4 gap-y-3 rounded-2xl border border-line bg-surface p-4 text-left transition hover:border-white/20 hover:bg-raised/60 md:grid-cols-[2fr_1fr_1fr_auto]"
    >
      <div className="col-span-2 flex items-center gap-3 md:col-span-1">
        <div className="flex -space-x-2">
          <span className="rounded-lg ring-2 ring-surface">
            <TokenIcon symbol={pool.token0.symbol} address={pool.token0.address} size={34} />
          </span>
          <span className="rounded-lg ring-2 ring-surface">
            <TokenIcon symbol={pool.token1.symbol} address={pool.token1.address} size={34} />
          </span>
        </div>
        <div className="min-w-0">
          <div className="display truncate text-base font-semibold">
            {pool.token0.symbol} / {pool.token1.symbol}
          </div>
          <div className="mt-0.5 flex gap-1.5 text-[11px] font-semibold">
            <span className="rounded-md bg-raised px-1.5 py-0.5 text-ink-2">{pool.feeBps / 100}%</span>
            {pool.kind === 'stable' && <span className="rounded-md bg-accent/15 px-1.5 py-0.5 text-accent">Stable</span>}
          </div>
        </div>
      </div>
      <Stat label="Value" value={tvl !== undefined ? `$${fmt(tvl, 6, 2)}` : '-'} />
      <Stat label="Yours" value={mine !== undefined ? `$${fmt(mine, 6, 2)}` : pool.userLp > 0n ? 'Yes' : '-'} />
      <span className="hidden min-h-9 items-center rounded-lg bg-raised px-3 text-xs font-semibold text-ink-2 md:inline-flex">Manage</span>
    </button>
  )
}

export function PoolsPanel() {
  const { pools: allPools, isLoading } = usePools()
  const { launches } = useLaunches(100)
  // Pools of coins still on their curve are locked and empty, so they stay out of the list.
  const pools = useMemo(() => {
    const locked = new Set(launches.filter((l) => !l.graduated).map((l) => l.pair.toLowerCase()))
    return allPools.filter((p) => !locked.has(p.address.toLowerCase()))
  }, [allPools, launches])
  const [creating, setCreating] = useState(false)
  const [selected, setSelected] = useState<string | undefined>()
  const selectedPool = pools.find((p) => p.address === selected)

  const totalTvl = useMemo(() => pools.reduce((sum, p) => sum + (poolTvl(p) ?? 0n), 0n), [pools])

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h1 className="display text-3xl font-bold">Pools</h1>
        <Button onClick={() => setCreating(true)} className="px-5">
          <Plus className="size-4" /> New pool
        </Button>
      </div>

      {pools.length > 0 && (
        <Surface className="grid grid-cols-3 gap-4 p-4">
          <Stat label="Pools" value={pools.length} />
          <Stat label="Stable" value={pools.filter((p) => p.kind === 'stable').length} />
          <Stat label="USDC value" value={`$${fmt(totalTvl, 6, 2)}`} />
        </Surface>
      )}

      {isLoading && (
        <div className="space-y-3">
          <Skeleton className="h-20" />
          <Skeleton className="h-20" />
        </div>
      )}
      {!isLoading && pools.length === 0 && (
        <Empty icon={<Droplets className="size-6" />} title="No pools yet" action={<Button onClick={() => setCreating(true)}>Create the first pool</Button>} />
      )}
      <div className="space-y-3">
        {pools.map((p) => (
          <PoolRow key={p.address} pool={p} onOpen={() => setSelected(p.address)} />
        ))}
      </div>

      <CreatePoolSheet open={creating} onClose={() => setCreating(false)} />
      <LiquiditySheet pool={selectedPool} onClose={() => setSelected(undefined)} />
    </div>
  )
}
