import { useState } from 'react'
import { TriangleAlert } from 'lucide-react'
import { erc20Abi } from 'viem'
import { useAccount, useReadContract } from 'wagmi'
import { launchpadAbi } from '@/lib/abis'
import { CHAIN_ID, LAUNCHPAD_ADDRESS, MEME_DECIMALS, USDC_ADDRESS } from '@/lib/contracts'
import { fmt, tryParse } from '@/lib/format'
import { formatUsdc } from '@/onchain-money'
import { useTx } from '@/hooks/useTx'
import { useLaunches } from '@/hooks/useLaunches'
import { isDuplicateTicker, knownMatch } from '@/lib/lookalike'
import { Chip, Field, Modal, Row, TxLink, inputClass } from './ui'
import { TxButton } from './TxButton'

const MAX_NAME = 32
const MAX_SYMBOL = 10
const MAX_DESC = 280
const encoder = new TextEncoder()
const byteLen = (s: string) => encoder.encode(s).length
const VT0 = 1_000_000_000n * 10n ** 18n

export function CreateTokenSheet({ open, onClose, target, onCreated }: { open: boolean; onClose: () => void; target: bigint | undefined; onCreated?: () => void }) {
  const { address: user } = useAccount()
  const [name, setName] = useState('')
  const [symbol, setSymbol] = useState('')
  const [description, setDescription] = useState('')
  const [buy, setBuy] = useState('')
  const { run, phase, label, lastHash } = useTx()
  const { launches } = useLaunches(100)
  const known = knownMatch(name, symbol)
  const blocked = known?.type === 'symbol'
  const duplicate = symbol.trim().length > 0 && isDuplicateTicker({ token: 'new', symbol, createdAt: Number.MAX_SAFE_INTEGER }, launches)
  const initialBuy = tryParse(buy, 6)

  const balance = useReadContract({
    address: USDC_ADDRESS,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [user ?? '0x0000000000000000000000000000000000000000'],
    chainId: CHAIN_ID,
    query: { enabled: !!user },
  })
  const bal = balance.data
  const insufficient = initialBuy !== undefined && bal !== undefined && initialBuy > bal

  // First purchase on a fresh curve: virtual USDC starts at target / 4, 1% fee.
  const expectedTokens = (() => {
    if (!initialBuy || !target) return undefined
    const vu0 = target / 4n
    const newVu = vu0 + (initialBuy - (initialBuy * 100n) / 10_000n)
    if (newVu > vu0 * 5n) return undefined
    return VT0 - (VT0 * vu0 + newVu - 1n) / newVu
  })()

  const valid = name.trim().length > 0 && byteLen(name.trim()) <= MAX_NAME && symbol.trim().length > 0 && byteLen(symbol.trim()) <= MAX_SYMBOL && byteLen(description) <= MAX_DESC && !insufficient && !blocked

  const submit = () => {
    if (!valid || !LAUNCHPAD_ADDRESS) return
    const pad = LAUNCHPAD_ADDRESS
    void run(async (ctx) => {
      if (initialBuy) await ctx.approve(USDC_ADDRESS, pad, initialBuy)
      await ctx.write('Launch', {
        address: pad,
        abi: launchpadAbi,
        functionName: 'createToken',
        args: [name.trim(), symbol.trim().toUpperCase(), description.trim(), initialBuy ?? 0n, 0n],
      })
      setName('')
      setSymbol('')
      setDescription('')
      setBuy('')
      onCreated?.()
      onClose()
    }, 'Coin launched')
  }

  return (
    <Modal open={open} onClose={onClose} title="Launch a coin">
      <div className="space-y-4">
        <div className="grid grid-cols-3 gap-3">
          <div className="col-span-2">
            <Field label="Name" hint={`${byteLen(name)}/${MAX_NAME}`}>
              <input value={name} onChange={(e) => setName(e.target.value)} placeholder="Arc Cat" className={inputClass} />
            </Field>
          </div>
          <Field label="Ticker">
            <input value={symbol} onChange={(e) => setSymbol(e.target.value.toUpperCase())} placeholder="ACAT" maxLength={MAX_SYMBOL} className={`${inputClass} mono`} />
          </Field>
        </div>
        {blocked && (
          <p className="flex items-start gap-2 rounded-xl border border-down/40 bg-down/10 p-3 text-sm text-down">
            <TriangleAlert className="mt-0.5 size-4 shrink-0" aria-hidden />
            That ticker belongs to a well-known token ({known.label}). Pick a different one.
          </p>
        )}
        {!blocked && (known || duplicate) && (
          <p className="flex items-start gap-2 rounded-xl border border-[#e8b84f]/40 bg-[#e8b84f]/10 p-3 text-sm text-[#e8b84f]">
            <TriangleAlert className="mt-0.5 size-4 shrink-0" aria-hidden />
            {known ? `The name mentions ${known.label}. Your coin will be flagged as a look-alike.` : 'Another coin already uses this ticker. Yours will be flagged as a duplicate.'}
          </p>
        )}
        <Field label="Description" hint={`${byteLen(description)}/${MAX_DESC}`}>
          <textarea value={description} onChange={(e) => setDescription(e.target.value)} rows={3} className={`${inputClass} py-2`} />
        </Field>
        <Field label="First buy" hint={bal !== undefined ? `Balance $${fmt(bal, 6, 2)}` : undefined}>
          <div className="space-y-2">
            <input
              inputMode="decimal"
              value={buy}
              onChange={(e) => /^\d*\.?\d{0,6}$/.test(e.target.value) && setBuy(e.target.value)}
              placeholder="0"
              className={`${inputClass} num`}
            />
            <div className="flex gap-2">
              {['1', '5', '10'].map((v) => (
                <Chip key={v} active={buy === v} onClick={() => setBuy(buy === v ? '' : v)}>
                  ${v}
                </Chip>
              ))}
              {bal !== undefined && bal > 0n && <Chip onClick={() => setBuy(formatUsdc(bal))}>Max</Chip>}
            </div>
          </div>
        </Field>
        <div className="space-y-1.5 rounded-xl border border-line p-3">
          <Row label="Supply" value="1,000,000,000" />
          <Row label="Graduates at" value={target ? `$${formatUsdc(target)}` : '-'} />
          <Row label="You earn" value="1% of trades" />
          {expectedTokens !== undefined && <Row label="First buy gets" value={`${fmt(expectedTokens, MEME_DECIMALS, 0)} ${symbol || ''}`} />}
        </div>
        <TxButton label={insufficient ? 'Not enough USDC' : 'Launch'} onClick={submit} disabled={!valid} phase={phase} stepLabel={label} />
        <div className="text-center">
          <TxLink hash={lastHash} />
        </div>
      </div>
    </Modal>
  )
}
