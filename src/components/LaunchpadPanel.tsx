import { useMemo, useState } from 'react'
import { Rocket, Search } from 'lucide-react'
import { motion } from 'framer-motion'
import { useAccount } from 'wagmi'
import { launchpadAbi } from '@/lib/abis'
import { LAUNCHPAD_ADDRESS } from '@/lib/contracts'
import { fmt } from '@/lib/format'
import { IS_MAINNET } from '@/lib/network'
import { coinWarnings } from '@/lib/lookalike'
import { formatUsdc } from '@/onchain-money'
import { marketCapRaw, useLaunchpadConfig, useLaunches } from '@/hooks/useLaunches'
import { useTx } from '@/hooks/useTx'
import { AnimatedNumber, Button, Empty, Segmented, Skeleton, Stat, Surface } from './ui'
import { useMediaQuery } from '@/hooks/useMediaQuery'
import { ActivityFeed } from './ActivityFeed'
import { CoinCard } from './CoinCard'
import { CoinPanel } from './CoinPanel'
import { CreateTokenSheet } from './CreateTokenSheet'
import { Spotlight } from './Spotlight'

type SortKey = 'new' | 'top' | 'close'

function initialCoin(): string | undefined {
  const value = new URLSearchParams(window.location.search).get('coin')
  return value && /^0x[0-9a-fA-F]{40}$/.test(value) ? value.toLowerCase() : undefined
}

function syncCoinParam(token: string | undefined) {
  const url = new URL(window.location.href)
  if (token) url.searchParams.set('coin', token)
  else url.searchParams.delete('coin')
  window.history.replaceState(null, '', `${url.pathname}${url.search}`)
}

export function LaunchpadPanel({ onGoSwap }: { onGoSwap: () => void }) {
  const { address: user } = useAccount()
  const isDesktop = useMediaQuery('(min-width: 1024px)')
  const [limit, setLimit] = useState(30)
  const { launches, isLoading, creatorFees, total, hasMore } = useLaunches(limit)
  const { graduationTarget } = useLaunchpadConfig()
  const [creating, setCreating] = useState(false)
  const [selected, setSelected] = useState<string | undefined>(initialCoin)
  const [query, setQuery] = useState('')
  const [sort, setSort] = useState<SortKey>('new')
  const { run, phase } = useTx()

  const visible = useMemo(() => {
    const q = query.trim().toLowerCase()
    const list = q ? launches.filter((l) => l.name.toLowerCase().includes(q) || l.symbol.toLowerCase().includes(q) || l.token.toLowerCase().startsWith(q)) : [...launches]
    if (sort === 'close') list.sort((a, b) => Number(a.graduated) - Number(b.graduated) || b.progressBps - a.progressBps)
    else if (sort === 'top') list.sort((a, b) => (marketCapRaw(b) > marketCapRaw(a) ? 1 : marketCapRaw(b) < marketCapRaw(a) ? -1 : 0))
    else list.sort((a, b) => b.createdAt - a.createdAt)
    return list
  }, [launches, query, sort])

  const graduated = launches.filter((l) => l.graduated).length
  const onCurves = launches.reduce((sum, l) => sum + l.realUsdc, 0n)
  const spotlight = useMemo(() => {
    const onCurve = launches.filter((l) => !l.graduated)
    if (onCurve.length > 0) return onCurve.reduce((best, l) => (l.progressBps > best.progressBps ? l : best))
    return launches[0]
  }, [launches])
  const selectedLaunch = launches.find((l) => l.token.toLowerCase() === selected)
  const warned = useMemo(() => new Set(launches.filter((l) => coinWarnings(l, launches).length > 0).map((l) => l.token)), [launches])

  const open = (token: string | undefined) => {
    setSelected(token?.toLowerCase())
    syncCoinParam(token?.toLowerCase())
  }

  const claim = () => {
    if (!LAUNCHPAD_ADDRESS) return
    const pad = LAUNCHPAD_ADDRESS
    void run(async (ctx) => {
      await ctx.write('Claim fees', { address: pad, abi: launchpadAbi, functionName: 'claimCreatorFees' })
    }, 'Fees claimed')
  }

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h1 className="display text-3xl font-bold">Launchpad</h1>
        <div className="flex items-center gap-2">
          {user && creatorFees > 0n && (
            <Button variant="ghost" onClick={claim} loading={phase !== 'idle'}>
              Claim {fmt(creatorFees, 6, 2)} USDC
            </Button>
          )}
          <Button onClick={() => setCreating(true)} className="px-5">
            <Rocket className="size-4" /> Launch coin
          </Button>
        </div>
      </div>

      {IS_MAINNET && (
        <p className="rounded-2xl border border-line bg-raised/60 px-4 py-3 text-sm text-ink-2">
          Anyone can launch a coin here. Most coins lose their value. Only spend what you can afford to lose.
        </p>
      )}

      <Surface className="grid grid-cols-2 overflow-hidden md:grid-cols-4 [&>*]:border-line [&>*]:p-4 [&>*:nth-child(even)]:border-l [&>*:nth-child(n+3)]:border-t md:[&>*:nth-child(n+3)]:border-t-0 md:[&>*+*]:border-l">
        <Stat label="Coins" value={<AnimatedNumber value={total} format={(n) => Math.round(n).toString()} />} />
        <Stat label="Graduated" value={<AnimatedNumber value={graduated} format={(n) => Math.round(n).toString()} />} />
        <Stat
          label="USDC on curves"
          value={<AnimatedNumber value={Number(onCurves) / 1e6} format={(n) => `$${n.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`} />}
        />
        <Stat label="Graduates at" value={graduationTarget ? `$${formatUsdc(graduationTarget)}` : '-'} />
      </Surface>

      {spotlight && <Spotlight launch={spotlight} target={graduationTarget} onOpen={() => open(spotlight.token)} />}

      <div className="grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_300px]">
        <div className="space-y-6">
        <div className="flex flex-wrap items-center gap-3">
          <label className="flex min-h-11 min-w-[220px] flex-1 items-center gap-2 rounded-xl border border-line bg-surface px-3 focus-within:border-accent">
            <Search className="size-4 shrink-0 text-muted" />
            <input value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Search coins" aria-label="Search coins" className="w-full bg-transparent text-sm outline-none" />
          </label>
          <Segmented
            label="Sort coins"
            value={sort}
            onChange={setSort}
            className="bg-surface"
            items={[
              { id: 'new', label: 'New' },
              { id: 'top', label: 'Top' },
              { id: 'close', label: 'Almost there' },
            ]}
          />
        </div>

        {isLoading && (
          <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-2">
            {[0, 1, 2].map((i) => (
              <Skeleton key={i} className="h-44" />
            ))}
          </div>
        )}
        {!isLoading && launches.length === 0 && (
          <Empty icon={<Rocket className="size-6" />} title="No coins yet" action={<Button onClick={() => setCreating(true)}>Launch the first one</Button>} />
        )}
        {launches.length > 0 && visible.length === 0 && <p className="py-10 text-center text-sm text-muted">Nothing matches.</p>}
        <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-2">
          {visible.map((l, i) => (
            <motion.div key={l.token} initial={{ opacity: 0, y: 12 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.28, delay: Math.min(i, 8) * 0.04 }}>
            <CoinCard
              name={l.name}
              symbol={l.symbol}
              seed={l.token}
              mcapRaw={marketCapRaw(l)}
              progressBps={l.progressBps}
              graduated={l.graduated}
              creator={l.creator}
              createdAt={l.createdAt}
              held={l.balance}
              mine={!!user && l.creator.toLowerCase() === user.toLowerCase()}
              warn={warned.has(l.token)}
              onOpen={() => open(l.token)}
            />
            </motion.div>
          ))}
        </div>
          {hasMore && (
            <div className="flex justify-center">
              <Button variant="ghost" onClick={() => setLimit((n) => n + 30)}>
                Show more
              </Button>
            </div>
          )}
        </div>
        {isDesktop && (
          <aside className="sticky top-24">
            <ActivityFeed launches={launches} onOpen={open} />
          </aside>
        )}
      </div>

      <CreateTokenSheet open={creating} onClose={() => setCreating(false)} target={graduationTarget} onCreated={() => setSort('new')} />
      <CoinPanel launch={selectedLaunch} warnings={selectedLaunch ? coinWarnings(selectedLaunch, launches) : []} target={graduationTarget} onClose={() => open(undefined)} onGoSwap={onGoSwap} />
    </div>
  )
}

