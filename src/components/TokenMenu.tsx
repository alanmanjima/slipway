import { useEffect, useRef, useState } from 'react'
import { Check, ChevronDown } from 'lucide-react'
import type { Address } from 'viem'
import { TokenIcon } from './ui'

export interface MenuToken {
  address: Address
  symbol: string
}

export function TokenMenu({ label, value, tokens, onChange }: { label: string; value: MenuToken | undefined; tokens: MenuToken[]; onChange: (a: Address) => void }) {
  const [open, setOpen] = useState(false)
  const ref = useRef<HTMLDivElement>(null)

  useEffect(() => {
    if (!open) return
    const onDown = (e: PointerEvent) => {
      if (ref.current && !ref.current.contains(e.target as Node)) setOpen(false)
    }
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && setOpen(false)
    window.addEventListener('pointerdown', onDown)
    window.addEventListener('keydown', onKey)
    return () => {
      window.removeEventListener('pointerdown', onDown)
      window.removeEventListener('keydown', onKey)
    }
  }, [open])

  return (
    <div ref={ref} className="relative shrink-0">
      <button
        type="button"
        aria-label={label}
        aria-haspopup="listbox"
        aria-expanded={open}
        onClick={() => setOpen((o) => !o)}
        className="inline-flex min-h-10 items-center gap-2 rounded-xl bg-raised px-2.5 text-sm font-semibold hover:bg-white/10"
      >
        {value ? <TokenIcon symbol={value.symbol} address={value.address} size={22} /> : <span className="size-[22px] rounded-md bg-white/10" />}
        {value?.symbol ?? 'Select'}
        <ChevronDown className="size-4 text-muted" />
      </button>
      {open && (
        <ul role="listbox" aria-label={label} className="absolute right-0 z-30 mt-2 max-h-64 w-52 overflow-y-auto rounded-xl border border-line bg-surface p-1 shadow-2xl shadow-black/50">
          {tokens.map((t) => (
            <li key={t.address} role="option" aria-selected={value?.address === t.address}>
              <button
                type="button"
                onClick={() => {
                  onChange(t.address)
                  setOpen(false)
                }}
                className="flex min-h-10 w-full items-center gap-2 rounded-lg px-2 text-left text-sm font-semibold hover:bg-white/10"
              >
                <TokenIcon symbol={t.symbol} address={t.address} size={22} />
                <span className="flex-1 truncate">{t.symbol}</span>
                {value?.address === t.address && <Check className="size-4 text-accent" />}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}
