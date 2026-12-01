import { useId, useState, type PointerEvent } from 'react'
import { fmt } from '@/lib/format'

export interface CurveTrade {
  key: string
  isBuy: boolean
  usdcAmount: bigint
  virtualUsdc: bigint
}

interface Props {
  /** Raw USDC needed to graduate. */
  target: bigint | undefined
  /** Current virtual USDC reserve of the coin. */
  virtualUsdc: bigint
  graduated: boolean
  trades?: CurveTrade[]
  variant?: 'mini' | 'full'
}

const W = 600
const STEPS = 64

/**
 * The coin's bonding curve: market cap against USDC raised, on a log scale.
 * Market cap is (start + raised)^2 / start, so it runs from 1x to 25x of the starting cap.
 * The dot and the trade markers are real positions read from the chain.
 */
export function CurveChart({ target, virtualUsdc, graduated, trades = [], variant = 'full' }: Props) {
  const id = useId()
  const [hover, setHover] = useState<string | undefined>()
  const full = variant === 'full'
  const H = full ? 250 : 190
  const pad = { l: 10, r: 10, t: 14, b: full ? 30 : 12 }

  if (!target || target <= 0n) return <div className="shimmer rounded-2xl" style={{ height: H }} aria-hidden />

  const t = Number(target) / 1e6
  const vu0 = t / 4
  const maxLog = Math.log(25)
  const px = (x: number) => pad.l + x * (W - pad.l - pad.r)
  const py = (mcapRatio: number) => pad.t + (1 - Math.log(mcapRatio) / maxLog) * (H - pad.t - pad.b)
  const ratioAt = (x: number) => (1 + 4 * x) ** 2
  const xOf = (vuRaw: bigint) => Math.min(1, Math.max(0, (Number(vuRaw) / 1e6 - vu0) / t))

  const xNow = graduated ? 1 : xOf(virtualUsdc)
  const curve = (from: number, to: number) => {
    const n = Math.max(2, Math.ceil(STEPS * (to - from)))
    return Array.from({ length: n + 1 }, (_, i) => {
      const x = from + ((to - from) * i) / n
      return `${i === 0 ? 'M' : 'L'}${px(x).toFixed(1)},${py(ratioAt(x)).toFixed(1)}`
    }).join(' ')
  }
  const past = curve(0, Math.max(xNow, 0.004))
  const area = `${past} L${px(Math.max(xNow, 0.004)).toFixed(1)},${H - pad.b} L${px(0).toFixed(1)},${H - pad.b} Z`
  const future = xNow < 1 ? curve(xNow, 1) : ''
  const nowX = px(xNow)
  const nowY = py(ratioAt(xNow))
  const color = graduated ? 'var(--up)' : 'var(--accent)'
  const nowCap = (Number(virtualUsdc) / 1e6) ** 2 / vu0

  const marks = trades.map((tr) => {
    const x = xOf(tr.virtualUsdc)
    return { ...tr, cx: px(x), cy: py(ratioAt(x)), cap: (Number(tr.virtualUsdc) / 1e6) ** 2 / vu0 }
  })
  const active = marks.find((m) => m.key === hover)

  const onMove = (e: PointerEvent<SVGSVGElement>) => {
    if (!full || marks.length === 0) return
    const rect = e.currentTarget.getBoundingClientRect()
    const x = ((e.clientX - rect.left) / rect.width) * W
    let best: (typeof marks)[number] | undefined
    for (const m of marks) if (!best || Math.abs(m.cx - x) < Math.abs(best.cx - x)) best = m
    setHover(best && Math.abs(best.cx - x) < 40 ? best.key : undefined)
  }

  return (
    <div className="relative">
      <svg
        viewBox={`0 0 ${W} ${H}`}
        className="w-full"
        role="img"
        aria-label={`Bonding curve. ${(xNow * 100).toFixed(1)} percent of the way to graduation.`}
        onPointerMove={onMove}
        onPointerLeave={() => setHover(undefined)}
      >
        <defs>
          <linearGradient id={`${id}-fill`} x1="0" x2="0" y1="0" y2="1">
            <stop offset="0%" stopColor={color} stopOpacity="0.32" />
            <stop offset="100%" stopColor={color} stopOpacity="0" />
          </linearGradient>
        </defs>
        {full &&
          [0.25, 0.5, 0.75].map((g) => (
            <line key={g} x1={pad.l} x2={W - pad.r} y1={pad.t + g * (H - pad.t - pad.b)} y2={pad.t + g * (H - pad.t - pad.b)} stroke="rgba(255,255,255,0.06)" strokeDasharray="2 6" />
          ))}
        <path d={`${curve(0, 1)} L${px(1).toFixed(1)},${H - pad.b} L${px(0).toFixed(1)},${H - pad.b} Z`} fill="rgba(255,255,255,0.035)" />
        {future && <path d={future} fill="none" stroke="rgba(255,255,255,0.32)" strokeWidth="2" strokeDasharray="2 6" strokeLinecap="round" />}
        {!graduated && <circle cx={px(1)} cy={py(ratioAt(1))} r="5" fill="var(--bg)" stroke="rgba(255,255,255,0.55)" strokeWidth="2" />}
        <path d={area} fill={`url(#${id}-fill)`} />
        <path d={past} fill="none" stroke={color} strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" />
        {marks.map((m) => (
          <circle key={m.key} cx={m.cx} cy={m.cy} r={m.key === hover ? 6 : 3.5} fill={m.isBuy ? 'var(--up)' : 'var(--down)'} stroke="var(--bg)" strokeWidth="1.5" />
        ))}
        {graduated ? (
          <circle cx={nowX} cy={nowY} r="6" fill="var(--up)" stroke="var(--bg)" strokeWidth="2" />
        ) : (
          <>
            <circle cx={nowX} cy={nowY} r="13" fill={color} opacity="0.16" />
            <circle cx={nowX} cy={nowY} r="6" fill="#fff" stroke={color} strokeWidth="3" />
          </>
        )}
      </svg>
      {full && !graduated && (
        <div
          className="pointer-events-none absolute whitespace-nowrap text-xs font-semibold text-ink"
          style={{
            left: `${(nowX / W) * 100}%`,
            top: `${(nowY / H) * 100}%`,
            transform: xNow < 0.7 ? 'translate(16px, -170%)' : 'translate(calc(-100% - 16px), -170%)',
          }}
        >
          Now ${nowCap.toFixed(nowCap >= 100 ? 0 : 2)}
        </div>
      )}
      {full && (
        <div className="pointer-events-none absolute inset-x-1 bottom-0 flex justify-between text-xs text-muted">
          <span>${vu0.toFixed(vu0 < 10 ? 2 : 0)} start</span>
          <span>${(vu0 * 25).toFixed(0)} at graduation</span>
        </div>
      )}
      {active && (
        <div
          className="pointer-events-none absolute -translate-x-1/2 -translate-y-full whitespace-nowrap rounded-lg border border-line bg-bg/95 px-2.5 py-1.5 text-xs shadow-lg"
          style={{ left: `${(active.cx / W) * 100}%`, top: `${(active.cy / H) * 100}%`, marginTop: -10 }}
        >
          <span className={active.isBuy ? 'font-semibold text-up' : 'font-semibold text-down'}>{active.isBuy ? 'Buy' : 'Sell'}</span>{' '}
          <span className="num text-ink-2">
            ${fmt(active.usdcAmount, 6, 2)} · cap ${active.cap.toFixed(active.cap >= 100 ? 0 : 2)}
          </span>
        </div>
      )}
    </div>
  )
}
