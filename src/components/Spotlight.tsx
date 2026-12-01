import { ArrowRight } from 'lucide-react'
import { fmt } from '@/lib/format'
import { formatUsdc } from '@/onchain-money'
import { marketCapRaw, type Launch } from '@/hooks/useLaunches'
import { AnimatedNumber, Button, Identicon, ProgressBar } from './ui'
import { CurveChart } from './CurveChart'

/** Featured coin: the one closest to graduating, or the newest when none is still on the curve. */
export function Spotlight({ launch, target, onOpen }: { launch: Launch; target: bigint | undefined; onOpen: () => void }) {
  const remaining = target && target > launch.realUsdc ? target - launch.realUsdc : 0n
  const mcap = Number(marketCapRaw(launch)) / 1e6

  return (
    <section className="relative overflow-hidden rounded-3xl border border-line bg-surface shadow-[inset_0_1px_0_rgba(255,255,255,0.05)]">
      <div className="pointer-events-none absolute inset-0 bg-[radial-gradient(560px_260px_at_0%_0%,rgba(172,198,233,0.14),transparent)]" aria-hidden />
      <div className="relative grid items-center gap-8 p-5 sm:p-7 md:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)]">
        <div className="space-y-5">
          <span className="inline-flex items-center gap-2 rounded-lg bg-accent/15 px-2.5 py-1 text-xs font-semibold text-accent">
            <span className="size-1.5 rounded-full bg-accent" aria-hidden />
            {launch.graduated ? 'Latest graduate' : 'Almost there'}
          </span>
          <div className="flex items-center gap-4">
            <Identicon seed={launch.token} size={56} className="rounded-2xl" />
            <div className="min-w-0">
              <div className="display truncate text-2xl font-bold">{launch.name}</div>
              <div className="text-sm text-muted">${launch.symbol}</div>
            </div>
          </div>
          <div className="flex items-end gap-8">
            <div>
              <div className="text-xs text-muted">Market cap</div>
              <div className="display num text-4xl font-bold">
                <AnimatedNumber value={mcap} format={(n) => `$${n.toFixed(n >= 100 ? 0 : 2)}`} />
              </div>
            </div>
            {!launch.graduated && remaining > 0n && (
              <div>
                <div className="text-xs text-muted">To graduate</div>
                <div className="display num text-xl font-semibold text-ink-2">${fmt(remaining, 6, 0)}</div>
              </div>
            )}
          </div>
          <div className="space-y-1.5">
            <ProgressBar bps={launch.graduated ? 10000 : launch.progressBps} done={launch.graduated} className="h-2" />
            <div className="num flex justify-between text-xs text-muted">
              <span>{launch.graduated ? '100' : (launch.progressBps / 100).toFixed(1)}%</span>
              {target !== undefined && <span>${formatUsdc(target)}</span>}
            </div>
          </div>
          <Button onClick={onOpen} className="w-full sm:w-auto sm:px-6">
            Trade <ArrowRight className="size-4" />
          </Button>
        </div>
        <div className="hidden md:block">
          <CurveChart variant="mini" target={target} virtualUsdc={launch.virtualUsdc} graduated={launch.graduated} />
        </div>
      </div>
    </section>
  )
}
