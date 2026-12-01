import { useEffect, useRef, useState, type ButtonHTMLAttributes, type ReactNode } from 'react'
import { AnimatePresence, animate, motion, useReducedMotion } from 'framer-motion'
import { ExternalLink, Loader2, X } from 'lucide-react'
import { TokenEURC, TokenUSDC } from '@web3icons/react'
import clsx from 'clsx'
import { buildTxExplorerUrl } from '@/onchain-facts'
import { CHAIN_ID, EURC_ADDRESS, USDC_ADDRESS } from '@/lib/contracts'
import { cleanAmountInput } from '@/lib/format'

export function Surface({ className, children }: { className?: string; children: ReactNode }) {
  return <section className={clsx('rounded-2xl border border-line bg-surface bg-[linear-gradient(180deg,rgba(255,255,255,0.035),transparent_55%)] shadow-[inset_0_1px_0_rgba(255,255,255,0.05),0_14px_36px_-22px_rgba(0,0,0,0.7)]', className)}>{children}</section>
}

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: 'primary' | 'buy' | 'sell' | 'ghost'
  size?: 'md' | 'sm'
  loading?: boolean
}

const VARIANTS: Record<NonNullable<ButtonProps['variant']>, string> = {
  primary: 'bg-[linear-gradient(180deg,#c9dcf3,#a6c1e6)] text-bg shadow-[inset_0_1px_0_rgba(255,255,255,0.6),0_8px_22px_-10px_rgba(172,198,233,0.7)] hover:brightness-105',
  buy: 'bg-[linear-gradient(180deg,#9be6b6,#6fcf94)] text-bg shadow-[inset_0_1px_0_rgba(255,255,255,0.5),0_8px_22px_-10px_rgba(127,216,160,0.6)] hover:brightness-105',
  sell: 'bg-[linear-gradient(180deg,#f59aa4,#e5707d)] text-bg shadow-[inset_0_1px_0_rgba(255,255,255,0.45),0_8px_22px_-10px_rgba(239,123,136,0.6)] hover:brightness-105',
  ghost: 'bg-raised text-ink-2 hover:bg-white/10',
}

export function Button({ variant = 'primary', size = 'md', loading, className, children, disabled, ...rest }: ButtonProps) {
  return (
    <button
      {...rest}
      disabled={disabled || loading}
      className={clsx(
        'inline-flex items-center justify-center gap-2 rounded-xl font-semibold transition active:scale-[0.98] disabled:cursor-not-allowed disabled:opacity-40',
        size === 'md' ? 'min-h-11 px-4 text-sm' : 'min-h-11 px-3 text-xs sm:min-h-9',
        VARIANTS[variant],
        className,
      )}
    >
      {loading && <Loader2 className="size-4 animate-spin" />}
      {children}
    </button>
  )
}

export function Segmented<T extends string>({
  items,
  value,
  onChange,
  tone,
  className,
  label,
}: {
  items: { id: T; label: ReactNode }[]
  value: T
  onChange: (v: T) => void
  tone?: (id: T) => 'up' | 'down' | undefined
  className?: string
  label: string
}) {
  return (
    <div role="group" aria-label={label} className={clsx('flex gap-1 rounded-xl bg-bg/60 p-1', className)}>
      {items.map((it) => {
        const active = it.id === value
        const t = tone?.(it.id)
        return (
          <button
            key={it.id}
            onClick={() => onChange(it.id)}
            aria-pressed={active}
            className={clsx(
              'min-h-11 flex-1 whitespace-nowrap rounded-lg px-3 text-sm font-semibold transition-colors sm:min-h-9',
              active ? (t === 'up' ? 'bg-up text-bg' : t === 'down' ? 'bg-down text-bg' : 'bg-raised text-ink') : 'text-muted hover:text-ink-2',
            )}
          >
            {it.label}
          </button>
        )
      })}
    </div>
  )
}

export function Chip({ active, onClick, children }: { active?: boolean; onClick: () => void; children: ReactNode }) {
  return (
    <button
      onClick={onClick}
      aria-pressed={active}
      className={clsx(
        'min-h-11 rounded-lg px-3 text-xs font-semibold transition-colors sm:min-h-9',
        active ? 'bg-accent text-bg' : 'bg-raised text-ink-2 hover:bg-white/10',
      )}
    >
      {children}
    </button>
  )
}

/** Deterministic pixel glyph for a coin, derived from its address. */
export function Identicon({ seed, size = 40, className }: { seed: string; size?: number; className?: string }) {
  const hex = seed.replace(/^0x/, '').padEnd(32, '0')
  const hue = parseInt(hex.slice(0, 2), 16) * (360 / 255)
  const cells: boolean[] = []
  for (let i = 0; i < 15; i++) cells.push(parseInt(hex[(i * 2 + 3) % hex.length], 16) % 3 !== 0)
  const rects: { x: number; y: number }[] = []
  for (let y = 0; y < 5; y++) {
    for (let x = 0; x < 3; x++) {
      if (!cells[y * 3 + x]) continue
      rects.push({ x, y })
      if (x < 2) rects.push({ x: 4 - x, y })
    }
  }
  return (
    <svg width={size} height={size} viewBox="-0.5 -0.5 6 6" className={clsx('shrink-0 rounded-xl', className)} aria-hidden>
      <rect x="-0.5" y="-0.5" width="6" height="6" fill={`hsl(${hue} 38% 20%)`} />
      {rects.map((r) => (
        <rect key={`${r.x}-${r.y}`} x={r.x} y={r.y} width="1" height="1" fill={`hsl(${hue} 72% 72%)`} />
      ))}
    </svg>
  )
}

export function TokenIcon({ symbol, address, size = 24 }: { symbol: string; address: string; size?: number }) {
  const lower = address.toLowerCase()
  if (lower === USDC_ADDRESS.toLowerCase()) return <TokenUSDC variant="branded" size={size} />
  if (EURC_ADDRESS && lower === EURC_ADDRESS.toLowerCase()) return <TokenEURC variant="branded" size={size} />
  return <Identicon seed={address || symbol} size={size} className="rounded-md" />
}

/** Eases between live values; only changes when the underlying data changes. */
export function AnimatedNumber({ value, format }: { value: number; format: (n: number) => string }) {
  const [shown, setShown] = useState(value)
  const from = useRef(value)
  const reduce = useReducedMotion()
  useEffect(() => {
    const controls = animate(from.current, value, {
      duration: reduce ? 0 : 0.6,
      ease: 'easeOut',
      onUpdate: (v) => {
        from.current = v
        setShown(v)
      },
    })
    return () => controls.stop()
  }, [value, reduce])
  return <>{format(shown)}</>
}

export function Stat({ label, value }: { label: string; value: ReactNode }) {
  return (
    <div className="min-w-0">
      <div className="truncate text-xs text-muted">{label}</div>
      <div className="display num truncate text-2xl font-semibold">{value}</div>
    </div>
  )
}

export function Row({ label, value }: { label: string; value: ReactNode }) {
  return (
    <div className="flex items-center justify-between gap-3 text-[13px]">
      <span className="text-muted">{label}</span>
      <span className="num text-right font-medium text-ink-2">{value}</span>
    </div>
  )
}

export function ProgressBar({ bps, done, className }: { bps: number; done?: boolean; className?: string }) {
  const pct = Math.min(100, Math.max(0, bps / 100))
  return (
    <div
      className={clsx('h-1.5 w-full overflow-hidden rounded-full bg-white/10', className)}
      role="progressbar"
      aria-valuenow={Math.round(pct)}
      aria-valuemin={0}
      aria-valuemax={100}
    >
      <div className={clsx('h-full rounded-full', done ? 'bg-up' : 'bg-accent')} style={{ width: `${pct}%` }} />
    </div>
  )
}

export function Skeleton({ className }: { className?: string }) {
  return <div className={clsx('shimmer rounded-xl', className)} />
}

export function Empty({ icon, title, action }: { icon: ReactNode; title: string; action?: ReactNode }) {
  return (
    <div className="flex flex-col items-center gap-3 rounded-2xl border border-dashed border-line px-6 py-12 text-center">
      <div className="flex size-12 items-center justify-center rounded-2xl bg-raised text-accent">{icon}</div>
      <div className="display text-lg font-semibold">{title}</div>
      {action}
    </div>
  )
}

export function Field({ label, hint, children }: { label: string; hint?: string; children: ReactNode }) {
  return (
    <label className="block">
      <div className="mb-1.5 flex justify-between text-xs text-muted">
        <span>{label}</span>
        {hint && <span className="num">{hint}</span>}
      </div>
      {children}
    </label>
  )
}

export const inputClass =
  'min-h-11 w-full rounded-xl border border-line bg-bg/60 px-3 text-sm text-ink outline-none transition-colors focus:border-accent'

export function AmountField({
  label,
  value,
  onChange,
  decimals,
  token,
  balance,
  onMax,
  readOnly,
}: {
  label: string
  value: string
  onChange?: (v: string) => void
  decimals: number
  token: ReactNode
  balance?: string
  onMax?: () => void
  readOnly?: boolean
}) {
  return (
    <div className="rounded-2xl border border-line bg-bg/60 p-4 transition-colors focus-within:border-accent/60">
      <div className="mb-2 flex items-center justify-between text-xs text-muted">
        <span>{label}</span>
        {balance && (
          <span className="num flex items-center gap-1.5">
            {balance}
            {onMax && (
              <button type="button" onClick={onMax} className="rounded-md bg-raised px-1.5 py-0.5 font-semibold text-accent hover:bg-white/10">
                Max
              </button>
            )}
          </span>
        )}
      </div>
      <div className="flex items-center gap-3">
        <input
          inputMode="decimal"
          value={value}
          readOnly={readOnly}
          placeholder="0"
          aria-label={label}
          onChange={(e) => {
            const next = cleanAmountInput(e.target.value, decimals)
            if (next !== undefined) onChange?.(next)
          }}
          className="display num w-full min-w-0 bg-transparent text-3xl font-semibold outline-none"
        />
        {token}
      </div>
    </div>
  )
}

export function TxLink({ hash }: { hash?: string }) {
  if (!hash) return null
  return (
    <a
      href={buildTxExplorerUrl(CHAIN_ID, hash)}
      target="_blank"
      rel="noreferrer"
      className="inline-flex items-center justify-center gap-1 text-xs font-semibold text-accent hover:underline"
    >
      View transaction <ExternalLink className="size-3" />
    </a>
  )
}

const MODAL_WIDTH = { md: 'sm:max-w-md', lg: 'sm:max-w-2xl', xl: 'sm:max-w-5xl' } as const

export function Modal({
  open,
  onClose,
  title,
  size = 'md',
  children,
}: {
  open: boolean
  onClose: () => void
  title: ReactNode
  size?: keyof typeof MODAL_WIDTH
  children: ReactNode
}) {
  const panelRef = useRef<HTMLElement>(null)
  useEffect(() => {
    if (!open) return
    const previous = document.activeElement as HTMLElement | null
    const overflow = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    panelRef.current?.focus()
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        onClose()
        return
      }
      if (e.key !== 'Tab' || !panelRef.current) return
      const focusable = Array.from(
        panelRef.current.querySelectorAll<HTMLElement>('a[href],button:not([disabled]),input:not([disabled]),textarea:not([disabled]),select:not([disabled]),[tabindex]:not([tabindex="-1"])'),
      )
      if (focusable.length === 0) return
      const first = focusable[0]
      const last = focusable[focusable.length - 1]
      const active = document.activeElement
      if (e.shiftKey && (active === first || active === panelRef.current)) {
        e.preventDefault()
        last.focus()
      } else if (!e.shiftKey && active === last) {
        e.preventDefault()
        first.focus()
      }
    }
    window.addEventListener('keydown', onKey)
    return () => {
      window.removeEventListener('keydown', onKey)
      document.body.style.overflow = overflow
      previous?.focus?.()
    }
  }, [open, onClose])

  return (
    <AnimatePresence>
      {open && (
        <motion.div
          className="fixed inset-0 z-50 flex items-end justify-center sm:items-center sm:p-6"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          transition={{ duration: 0.16 }}
          onClick={onClose}
        >
          <div className="absolute inset-0 bg-black/60" />
          <motion.section
            ref={panelRef}
            tabIndex={-1}
            role="dialog"
            aria-modal="true"
            className={clsx('relative flex outline-none max-h-[94dvh] w-full flex-col overflow-hidden rounded-t-3xl border border-line bg-surface sm:rounded-3xl', MODAL_WIDTH[size])}
            initial={{ y: 24, opacity: 0 }}
            animate={{ y: 0, opacity: 1 }}
            exit={{ y: 24, opacity: 0 }}
            transition={{ type: 'spring', stiffness: 420, damping: 36 }}
            onClick={(e) => e.stopPropagation()}
          >
            <div className="flex items-center justify-between gap-3 border-b border-line px-5 py-3">
              <h2 className="display min-w-0 truncate text-lg font-semibold">{title}</h2>
              <button onClick={onClose} aria-label="Close" className="flex size-10 shrink-0 items-center justify-center rounded-xl text-muted hover:bg-white/10 hover:text-ink">
                <X className="size-5" />
              </button>
            </div>
            <div className="overflow-y-auto p-5 pb-24 md:pb-5">{children}</div>
          </motion.section>
        </motion.div>
      )}
    </AnimatePresence>
  )
}
