import { useState } from 'react'
import { erc20Abi } from 'viem'
import { useAccount, useReadContracts } from 'wagmi'
import { routerAbi } from '@/lib/abis'
import { CHAIN_ID, ROUTER_ADDRESS } from '@/lib/contracts'
import { applySlippage, fmt, tryParse } from '@/lib/format'
import type { Pool, TokenMeta } from '@/hooks/usePools'
import { useTx } from '@/hooks/useTx'
import { AmountField, Chip, Modal, Row, Segmented, TokenIcon, TxLink } from './ui'
import { TxButton } from './TxButton'

const SLIPPAGE_BPS = 100
const PERCENTS = [25, 50, 75, 100] as const

function TokenTag({ token }: { token: TokenMeta }) {
  return (
    <span className="inline-flex min-h-10 shrink-0 items-center gap-2 rounded-xl bg-raised px-2.5 text-sm font-semibold">
      <TokenIcon symbol={token.symbol} address={token.address} size={22} />
      {token.symbol}
    </span>
  )
}

export function LiquiditySheet({ pool, onClose }: { pool: Pool | undefined; onClose: () => void }) {
  const [tab, setTab] = useState<'add' | 'remove'>('add')
  return (
    <Modal
      open={!!pool}
      onClose={onClose}
      title={
        pool && (
          <span className="flex items-center gap-2">
            {pool.token0.symbol} / {pool.token1.symbol}
            <span className="rounded-md bg-raised px-1.5 py-0.5 text-[11px] font-semibold text-ink-2">{pool.feeBps / 100}%</span>
          </span>
        )
      }
    >
      {pool && (
        <div className="space-y-4">
          <Segmented
            label="Liquidity action"
            value={tab}
            onChange={setTab}
            items={[
              { id: 'add', label: 'Add' },
              { id: 'remove', label: 'Remove' },
            ]}
          />
          {tab === 'add' ? <AddForm pool={pool} /> : <RemoveForm pool={pool} />}
        </div>
      )}
    </Modal>
  )
}

function useBalances(pool: Pool) {
  const { address: user } = useAccount()
  const base = { abi: erc20Abi, functionName: 'balanceOf', args: [user ?? '0x0000000000000000000000000000000000000000'], chainId: CHAIN_ID } as const
  const { data } = useReadContracts({
    contracts: [
      { ...base, address: pool.token0.address },
      { ...base, address: pool.token1.address },
    ],
    query: { enabled: !!user, refetchInterval: 10_000 },
  })
  return { b0: data?.[0]?.result, b1: data?.[1]?.result, user }
}

function AddForm({ pool }: { pool: Pool }) {
  const { b0, b1, user } = useBalances(pool)
  const [a0, setA0] = useState('')
  const [a1, setA1] = useState('')
  const { run, phase, label, lastHash } = useTx()
  const empty = pool.reserve0 === 0n || pool.reserve1 === 0n
  const d0 = pool.token0.decimals
  const d1 = pool.token1.decimals

  const onA0 = (v: string) => {
    setA0(v)
    const raw = tryParse(v, d0)
    if (!empty && raw) setA1(fmt((raw * pool.reserve1) / pool.reserve0, d1, d1).replace(/,/g, ''))
    else if (!empty) setA1('')
  }
  const onA1 = (v: string) => {
    setA1(v)
    const raw = tryParse(v, d1)
    if (!empty && raw) setA0(fmt((raw * pool.reserve0) / pool.reserve1, d0, d0).replace(/,/g, ''))
    else if (!empty) setA0('')
  }
  const r0 = tryParse(a0, d0)
  const r1 = tryParse(a1, d1)
  const insufficient = (r0 !== undefined && b0 !== undefined && r0 > b0) || (r1 !== undefined && b1 !== undefined && r1 > b1)
  const share = r0 && !empty ? Number((r0 * 10_000n) / (pool.reserve0 + r0)) / 100 : undefined

  const submit = () => {
    if (!user || !r0 || !r1 || !ROUTER_ADDRESS) return
    const router = ROUTER_ADDRESS
    void run(async (ctx) => {
      await ctx.approve(pool.token0.address, router, r0)
      await ctx.approve(pool.token1.address, router, r1)
      await ctx.write('Add liquidity', {
        address: router,
        abi: routerAbi,
        functionName: 'addLiquidity',
        args: [pool.address, r0, r1, empty ? 0n : applySlippage(r0, SLIPPAGE_BPS), empty ? 0n : applySlippage(r1, SLIPPAGE_BPS), user, BigInt(Math.floor(Date.now() / 1000) + 1200)],
      })
      setA0('')
      setA1('')
    }, 'Liquidity added')
  }

  return (
    <div className="space-y-3">
      {empty && <p className="rounded-xl bg-accent/10 px-3 py-2 text-xs text-accent">Empty pool. Your amounts set the starting price.</p>}
      <AmountField
        label="Deposit"
        value={a0}
        onChange={onA0}
        decimals={d0}
        token={<TokenTag token={pool.token0} />}
        balance={b0 !== undefined ? fmt(b0, d0, 4) : undefined}
        onMax={b0 ? () => onA0(fmt(b0, d0, d0).replace(/,/g, '')) : undefined}
      />
      <AmountField
        label="Deposit"
        value={a1}
        onChange={onA1}
        decimals={d1}
        token={<TokenTag token={pool.token1} />}
        balance={b1 !== undefined ? fmt(b1, d1, 4) : undefined}
        onMax={b1 ? () => onA1(fmt(b1, d1, d1).replace(/,/g, '')) : undefined}
      />
      {share !== undefined && <Row label="Pool share" value={`${share.toFixed(2)}%`} />}
      <TxButton label={insufficient ? 'Not enough balance' : r0 && r1 ? 'Add liquidity' : 'Enter amounts'} onClick={submit} disabled={!r0 || !r1 || insufficient} phase={phase} stepLabel={label} />
      <div className="text-center">
        <TxLink hash={lastHash} />
      </div>
    </div>
  )
}

function RemoveForm({ pool }: { pool: Pool }) {
  const { address: user } = useAccount()
  const [pct, setPct] = useState<number>(50)
  const { run, phase, label, lastHash } = useTx()
  const lp = (pool.userLp * BigInt(pct)) / 100n
  const out0 = pool.totalSupply > 0n ? (lp * pool.reserve0) / pool.totalSupply : 0n
  const out1 = pool.totalSupply > 0n ? (lp * pool.reserve1) / pool.totalSupply : 0n

  const submit = () => {
    if (!user || lp === 0n || !ROUTER_ADDRESS) return
    const router = ROUTER_ADDRESS
    void run(async (ctx) => {
      await ctx.approve(pool.address, router, lp)
      await ctx.write('Remove liquidity', {
        address: router,
        abi: routerAbi,
        functionName: 'removeLiquidity',
        args: [pool.address, lp, applySlippage(out0, SLIPPAGE_BPS), applySlippage(out1, SLIPPAGE_BPS), user, BigInt(Math.floor(Date.now() / 1000) + 1200)],
      })
    }, 'Liquidity removed')
  }

  if (pool.userLp === 0n) return <p className="py-6 text-center text-sm text-muted">You have no liquidity here.</p>

  return (
    <div className="space-y-4">
      <div className="rounded-2xl border border-line bg-bg/60 p-4">
        <div className="display num text-4xl font-semibold">{pct}%</div>
        <div className="mt-3 flex gap-2">
          {PERCENTS.map((p) => (
            <Chip key={p} active={pct === p} onClick={() => setPct(p)}>
              {p}%
            </Chip>
          ))}
        </div>
      </div>
      <div className="space-y-1.5">
        <Row label={pool.token0.symbol} value={fmt(out0, pool.token0.decimals, 6)} />
        <Row label={pool.token1.symbol} value={fmt(out1, pool.token1.decimals, 6)} />
      </div>
      <TxButton label="Remove liquidity" onClick={submit} disabled={lp === 0n} phase={phase} stepLabel={label} />
      <div className="text-center">
        <TxLink hash={lastHash} />
      </div>
    </div>
  )
}
