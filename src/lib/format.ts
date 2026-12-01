import { formatUnitsFixed, parseUnitsExact } from '@/onchain-money'

export const shortAddr = (addr: string) => `${addr.slice(0, 6)}...${addr.slice(-4)}`

/** Group digits and trim to a readable number of decimals. */
export function fmt(raw: bigint, decimals: number, digits = 4): string {
  const fixed = formatUnitsFixed(raw, decimals, digits)
  const [whole, frac] = fixed.split('.')
  const grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, ',')
  const trimmed = frac ? frac.replace(/0+$/, '') : ''
  return trimmed ? `${grouped}.${trimmed}` : grouped
}

/** Compact form for very large token amounts (1.2M, 340K). */
export function fmtCompact(raw: bigint, decimals: number): string {
  const whole = Number(raw / 10n ** BigInt(Math.max(decimals - 2, 0))) / 100
  return new Intl.NumberFormat('en-US', { notation: 'compact', maximumFractionDigits: 2 }).format(whole)
}

/** Parse a user-typed amount; returns undefined for empty, zero or invalid input. */
export function tryParse(value: string, decimals: number): bigint | undefined {
  if (!value || value === '.') return undefined
  try {
    const raw = parseUnitsExact(value, decimals)
    return raw > 0n ? raw : undefined
  } catch {
    return undefined
  }
}

export function cleanAmountInput(value: string, decimals: number): string | undefined {
  if (value !== '' && !/^\d*\.?\d*$/.test(value)) return undefined
  const dot = value.indexOf('.')
  if (dot !== -1 && value.length - dot - 1 > decimals) return undefined
  return value
}

export function applySlippage(raw: bigint, bps: number): bigint {
  return (raw * BigInt(10_000 - bps)) / 10_000n
}

export function parseTxError(error: unknown): string | undefined {
  const err = error as { code?: number; shortMessage?: string; message?: string } | undefined
  const message = (err?.shortMessage ?? err?.message ?? '').toLowerCase()
  if (!message) return 'Something went wrong. Please try again.'
  if (err?.code === 4001 || message.includes('user rejected') || message.includes('user denied')) return undefined
  if (message.includes('insufficient funds') || message.includes('exceeds balance')) return 'Insufficient balance for this transaction.'
  if (message.includes('slippage')) return 'Price moved beyond your slippage limit. Try again.'
  if (message.includes('alreadygraduated')) return 'This coin has already graduated to its pool.'
  if (message.includes('reverted')) return 'The transaction was rejected by the contract.'
  if (message.includes('network') || message.includes('timeout')) return 'Network issue. Check your connection and retry.'
  return 'Something went wrong. Please try again.'
}
