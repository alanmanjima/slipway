import { Check, TriangleAlert } from 'lucide-react'
import clsx from 'clsx'
import { MEME_DECIMALS } from '@/lib/contracts'
import { fmt, shortAddr } from '@/lib/format'
import { Identicon, ProgressBar } from './ui'

export function timeAgo(unixSeconds: number): string {
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - unixSeconds)
  if (diff < 60) return 'now'
  if (diff < 3600) return `${Math.floor(diff / 60)}m`
  if (diff < 86400) return `${Math.floor(diff / 3600)}h`
  return `${Math.floor(diff / 86400)}d`
}

export interface CoinCardProps {
  name: string
  symbol: string
  seed: string
  mcapRaw: bigint
  progressBps: number
  graduated?: boolean
  creator?: string
  createdAt?: number
  held?: bigint
  mine?: boolean
  warn?: boolean
  onOpen?: () => void
}

export function CoinCard({ name, symbol, seed, mcapRaw, progressBps, graduated, creator, createdAt, held, mine, warn, onOpen }: CoinCardProps) {
  const Tag = onOpen ? 'button' : 'div'
  return (
    <Tag
      onClick={onOpen}
      className={clsx(
        'group flex w-full flex-col gap-4 rounded-2xl border border-line bg-surface bg-[linear-gradient(180deg,rgba(255,255,255,0.035),transparent_55%)] p-4 text-left shadow-[inset_0_1px_0_rgba(255,255,255,0.05)]',
        onOpen && 'transition hover:-translate-y-0.5 hover:border-white/20 hover:bg-raised/60 hover:shadow-[0_16px_36px_-20px_rgba(172,198,233,0.45)]',
      )}
    >
      <div className="flex items-center gap-3">
        <Identicon seed={seed} size={52} className="rounded-2xl" />
        <div className="min-w-0 flex-1">
          <div className="display truncate text-base font-semibold">{name || 'Untitled'}</div>
          <div className="mono flex items-center gap-2 truncate text-xs text-muted">
            <span className="truncate">${symbol || 'TICKER'}</span>
            {warn && (
              <span className="inline-flex shrink-0 items-center gap-1 rounded-md bg-[#e8b84f]/15 px-1.5 py-0.5 font-sans text-[11px] font-semibold text-[#e8b84f]">
                <TriangleAlert className="size-3" aria-hidden /> Look-alike
              </span>
            )}
          </div>
        </div>
        {graduated ? (
          <span className="inline-flex items-center gap-1 rounded-lg bg-up/15 px-2 py-1 text-[11px] font-semibold text-up">
            <Check className="size-3" /> Graduated
          </span>
        ) : (
          mine && <span className="rounded-lg bg-raised px-2 py-1 text-[11px] font-semibold text-ink-2">Yours</span>
        )}
      </div>

      <div className="flex items-end justify-between">
        <div>
          <div className="text-[11px] uppercase tracking-wider text-muted">Market cap</div>
          <div className="display num text-2xl font-semibold">${fmt(mcapRaw, 6, 2)}</div>
        </div>
        <div className="num text-right text-sm font-semibold text-ink-2">{graduated ? '100' : (progressBps / 100).toFixed(1)}%</div>
      </div>

      <ProgressBar bps={graduated ? 10000 : progressBps} done={graduated} />

      <div className="flex items-center justify-between text-xs text-muted">
        <span className="mono">{creator ? shortAddr(creator) : 'you'}</span>
        <span className="num">
          {held !== undefined && held > 0n ? `Holding ${fmt(held, MEME_DECIMALS, 0)}` : createdAt ? timeAgo(createdAt) : 'now'}
        </span>
      </div>
    </Tag>
  )
}
