import { ArrowDownRight, ArrowUpRight, Rocket } from 'lucide-react'
import { fmt, shortAddr } from '@/lib/format'
import { useActivity } from '@/hooks/useActivity'
import type { Launch } from '@/hooks/useLaunches'
import { Skeleton, Surface } from './ui'

const KIND = {
  buy: { label: 'Bought', tone: 'text-up bg-up/15', Icon: ArrowUpRight },
  sell: { label: 'Sold', tone: 'text-down bg-down/15', Icon: ArrowDownRight },
  launch: { label: 'Launched', tone: 'text-accent bg-accent/15', Icon: Rocket },
} as const

export function ActivityFeed({ launches, onOpen }: { launches: Launch[]; onOpen: (token: string) => void }) {
  const { data, isLoading } = useActivity()
  const symbolOf = (token: string) => launches.find((l) => l.token.toLowerCase() === token.toLowerCase())?.symbol

  return (
    <Surface className="p-4">
      <div className="mb-3 flex items-center justify-between">
        <h2 className="display text-sm font-semibold">Activity</h2>
        <span className="flex items-center gap-1.5 text-[11px] text-muted">
          <span className="size-1.5 rounded-full bg-up" aria-hidden /> Live
        </span>
      </div>
      {isLoading && (
        <div className="space-y-2">
          {[0, 1, 2, 3].map((i) => (
            <Skeleton key={i} className="h-9" />
          ))}
        </div>
      )}
      {!isLoading && (data?.length ?? 0) === 0 && <p className="py-6 text-center text-sm text-muted">Quiet for now.</p>}
      <ul className="space-y-1">
        {data?.map((row) => {
          const k = KIND[row.kind]
          const symbol = symbolOf(row.token)
          return (
            <li key={row.key}>
              <button onClick={() => onOpen(row.token)} className="flex min-h-11 w-full items-center gap-3 rounded-xl px-2 text-left transition-colors hover:bg-white/5">
                <span className={`flex size-7 shrink-0 items-center justify-center rounded-lg ${k.tone}`}>
                  <k.Icon className="size-4" />
                </span>
                <span className="min-w-0 flex-1">
                  <span className="num block truncate text-[13px] font-semibold">
                    {row.usdcAmount !== undefined ? `$${fmt(row.usdcAmount, 6, 2)} ` : ''}
                    <span className="mono font-medium text-ink-2">{symbol ? `$${symbol}` : shortAddr(row.token)}</span>
                  </span>
                  <span className="mono block truncate text-[11px] text-muted">
                    {k.label} · {shortAddr(row.who)}
                  </span>
                </span>
              </button>
            </li>
          )
        })}
      </ul>
    </Surface>
  )
}
