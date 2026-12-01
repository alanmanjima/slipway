/** Helpers that flag coins imitating well-known tokens or an earlier coin. Names and tickers are free text onchain. */

const CONFUSABLES: Record<string, string> = { '0': 'o', '1': 'l', '3': 'e', '4': 'a', '5': 's', '7': 't', $: 's', '@': 'a', '!': 'i' }

/** Lowercases, strips accents and spacing, and maps look-alike characters so "U5DC" and "usdc" compare equal. */
export function normalize(text: string): string {
  return text
    .normalize('NFKD')
    .toLowerCase()
    .replace(/[\u0300-\u036f]/g, '')
    .split('')
    .map((c) => CONFUSABLES[c] ?? c)
    .join('')
    .replace(/[^a-z]/g, '')
}

/** Tickers that belong to well-known tokens. */
const KNOWN_SYMBOLS = [
  'USDC', 'EURC', 'USDT', 'DAI', 'USDE', 'PYUSD', 'TUSD', 'FDUSD', 'USD', 'EUR',
  'ETH', 'WETH', 'BTC', 'WBTC', 'SOL', 'BNB', 'XRP', 'ADA', 'DOGE', 'SHIB', 'PEPE', 'AVAX', 'LINK', 'UNI', 'MATIC',
].map(normalize)

/** Names that appear inside a coin name when it trades on someone else's reputation. */
const KNOWN_BRANDS = ['circle', 'tether', 'coinbase', 'binance', 'bitcoin', 'ethereum', 'solana', 'usdc', 'eurc', 'usdt']

function displayBrand(brand: string): string {
  return brand.length <= 4 ? brand.toUpperCase() : brand.charAt(0).toUpperCase() + brand.slice(1)
}

export interface KnownMatch {
  /** "symbol": the ticker is taken by a well-known token. "name": the name mentions a well-known brand. */
  type: 'symbol' | 'name'
  label: string
}

export function knownMatch(name: string, symbol: string): KnownMatch | undefined {
  const s = normalize(symbol)
  if (s) {
    const hit = KNOWN_SYMBOLS.indexOf(s)
    if (hit !== -1) return { type: 'symbol', label: s.toUpperCase() }
  }
  const n = normalize(name)
  const brand = KNOWN_BRANDS.find((b) => n.includes(b) || s === b)
  return brand ? { type: 'name', label: displayBrand(brand) } : undefined
}

interface CoinLike {
  token: string
  symbol: string
  createdAt: number
}

/** True when an earlier coin (or, on a tie, a lower address) already uses this coin's ticker. */
export function isDuplicateTicker(coin: CoinLike, all: readonly CoinLike[]): boolean {
  const key = normalize(coin.symbol)
  if (!key) return false
  return all.some(
    (o) =>
      o.token !== coin.token &&
      normalize(o.symbol) === key &&
      (o.createdAt < coin.createdAt || (o.createdAt === coin.createdAt && o.token.toLowerCase() < coin.token.toLowerCase())),
  )
}

/** Plain-language warnings for a launched coin. Empty when nothing looks off. */
export function coinWarnings(coin: CoinLike & { name: string }, all: readonly CoinLike[]): string[] {
  const out: string[] = []
  const known = knownMatch(coin.name, coin.symbol)
  if (known) {
    out.push(
      known.type === 'symbol'
        ? `The ticker matches ${known.label}. This is not that token.`
        : `The name mentions ${known.label}. This coin is not affiliated with it.`,
    )
  }
  if (isDuplicateTicker(coin, all)) out.push('An earlier coin already uses this ticker.')
  return out
}
