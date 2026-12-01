import { useState } from 'react'
import { isAddress } from 'viem'
import { useReadContract } from 'wagmi'
import { factoryAbi } from '@/lib/abis'
import { CHAIN_ID, EURC_ADDRESS, FACTORY_ADDRESS, POOL_FEE_TIERS, STABLE_FACTORY_ADDRESS, STABLE_FEE_TIERS, USDC_ADDRESS, type PoolKind } from '@/lib/contracts'
import { useTokenMetas } from '@/hooks/usePools'
import { useTx } from '@/hooks/useTx'
import { Chip, Modal, Segmented, TxLink, inputClass } from './ui'
import { TxButton } from './TxButton'

function TokenPicker({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  const presets = [{ name: 'USDC', address: USDC_ADDRESS as string }, ...(EURC_ADDRESS ? [{ name: 'EURC', address: EURC_ADDRESS as string }] : [])]
  const valid = isAddress(value)
  const metas = useTokenMetas(valid ? [value] : [])
  const meta = valid ? metas.get(value.toLowerCase()) : undefined
  return (
    <div className="space-y-2">
      <div className="flex items-center justify-between">
        <span className="text-xs text-muted">{label}</span>
        <div className="flex gap-1.5">
          {presets.map((p) => (
            <Chip key={p.name} active={value.toLowerCase() === p.address.toLowerCase()} onClick={() => onChange(p.address)}>
              {p.name}
            </Chip>
          ))}
        </div>
      </div>
      <input value={value} onChange={(e) => onChange(e.target.value.trim())} placeholder="0x token address" aria-label={`${label} address`} className={`${inputClass} mono text-xs`} />
      <div className={`h-4 text-xs ${value && !valid ? 'text-down' : 'text-up'}`}>{value && !valid ? 'Invalid address' : meta ? meta.symbol : ''}</div>
    </div>
  )
}

export function CreatePoolSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const [kind, setKind] = useState<PoolKind>('stable')
  const [a, setA] = useState<string>(USDC_ADDRESS)
  const [b, setB] = useState<string>(EURC_ADDRESS ?? '')
  const [standardFee, setStandardFee] = useState<number>(30)
  const [stableFee, setStableFee] = useState<number>(1)
  const { run, phase, label, lastHash } = useTx()
  const factory = kind === 'stable' ? STABLE_FACTORY_ADDRESS : FACTORY_ADDRESS
  const fee = kind === 'stable' ? stableFee : standardFee
  const tiers: readonly number[] = kind === 'stable' ? STABLE_FEE_TIERS : POOL_FEE_TIERS
  const setFee = kind === 'stable' ? setStableFee : setStandardFee
  const ready = isAddress(a) && isAddress(b) && a.toLowerCase() !== b.toLowerCase()
  const existing = useReadContract({
    address: factory,
    abi: factoryAbi,
    functionName: 'getPair',
    args: ready ? [a, b, BigInt(fee)] : undefined,
    chainId: CHAIN_ID,
    query: { enabled: !!factory && ready },
  })
  const exists = !!existing.data && existing.data !== '0x0000000000000000000000000000000000000000'

  const submit = () => {
    if (!ready || !factory) return
    void run(async (ctx) => {
      await ctx.write('Create pool', { address: factory, abi: factoryAbi, functionName: 'createPair', args: [a, b, BigInt(fee)] })
      onClose()
    }, 'Pool created')
  }

  return (
    <Modal open={open} onClose={onClose} title="New pool">
      <div className="space-y-4">
        <Segmented
          label="Pool type"
          value={kind}
          onChange={setKind}
          items={[
            { id: 'stable', label: 'Stable' },
            { id: 'standard', label: 'Standard' },
          ]}
        />
        <TokenPicker label="Token A" value={a} onChange={setA} />
        <TokenPicker label="Token B" value={b} onChange={setB} />
        <div>
          <div className="mb-2 text-xs text-muted">Fee</div>
          <div className="flex gap-2">
            {tiers.map((t) => (
              <Chip key={t} active={fee === t} onClick={() => setFee(t)}>
                {t / 100}%
              </Chip>
            ))}
          </div>
        </div>
        {exists && <p className="text-sm text-down">This pool already exists.</p>}
        <TxButton label="Create pool" onClick={submit} disabled={!ready || exists || !factory} phase={phase} stepLabel={label} />
        <div className="text-center">
          <TxLink hash={lastHash} />
        </div>
      </div>
    </Modal>
  )
}
