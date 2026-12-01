import { ConnectKitButton } from 'connectkit'
import { erc20Abi } from 'viem'
import { ArrowDownUp, Droplets, Rocket, Route, Wallet as WalletIcon } from 'lucide-react'
import { TokenUSDC } from '@web3icons/react'
import clsx from 'clsx'
import type { ReactNode } from 'react'
import { useAccount, useReadContract, useSwitchChain } from 'wagmi'
import { CHAIN_ID, USDC_ADDRESS } from '@/lib/contracts'
import { fmt } from '@/lib/format'
import { NETWORK_LABEL } from '@/lib/network'
import { Button } from './ui'

export type Tab = 'launchpad' | 'swap' | 'pools' | 'portfolio' | 'bridge'

const TABS = [
  { id: 'launchpad', label: 'Launchpad', icon: Rocket },
  { id: 'swap', label: 'Swap', icon: ArrowDownUp },
  { id: 'pools', label: 'Pools', icon: Droplets },
  { id: 'portfolio', label: 'Portfolio', icon: WalletIcon },
  { id: 'bridge', label: 'Bridge', icon: Route },
] as const

function Logo() {
  return (
    <div className="flex items-center gap-2">
      <svg width="26" height="26" viewBox="0 0 26 26" fill="none" aria-hidden>
        <path d="M4 21C11 21 15.5 16.5 21 5.5" stroke="var(--accent)" strokeWidth="3.6" strokeLinecap="round" />
        <circle cx="21" cy="5.5" r="3.2" fill="var(--up)" />
      </svg>
      <span className="display text-lg font-bold tracking-tight">Slipway</span>
    </div>
  )
}

function Wallet() {
  const { address, chainId, isConnected } = useAccount()
  const { switchChain, isPending } = useSwitchChain()
  const balance = useReadContract({
    address: USDC_ADDRESS,
    abi: erc20Abi,
    functionName: 'balanceOf',
    args: [address ?? '0x0000000000000000000000000000000000000000'],
    chainId: CHAIN_ID,
    query: { enabled: !!address, refetchInterval: 10_000 },
  })
  const bal = balance.data

  if (isConnected && chainId !== CHAIN_ID) {
    return (
      <Button size="sm" variant="sell" loading={isPending} onClick={() => switchChain({ chainId: CHAIN_ID })}>
        Switch to Arc
      </Button>
    )
  }
  return (
    <div className="flex items-center gap-2">
      <span className="hidden min-h-9 items-center gap-2 rounded-xl border border-line px-3 text-xs font-semibold text-ink-2 lg:inline-flex">
        <span className="size-1.5 rounded-full bg-up" aria-hidden />
        {NETWORK_LABEL}
      </span>
      {bal !== undefined && (
        <span className="num hidden min-h-9 items-center gap-1.5 rounded-xl bg-raised px-3 text-sm font-semibold sm:inline-flex">
          <TokenUSDC variant="branded" size={16} />
          {fmt(bal, 6, 2)}
        </span>
      )}
      <ConnectKitButton.Custom>
        {({ show, isConnected: connected, truncatedAddress }) => (
          <Button size="sm" variant={connected ? 'ghost' : 'primary'} onClick={show} className={connected ? 'mono' : undefined}>
            {connected ? truncatedAddress : 'Connect'}
          </Button>
        )}
      </ConnectKitButton.Custom>
    </div>
  )
}

export function Header({ tab, onTab }: { tab: Tab; onTab: (t: Tab) => void }) {
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-bg/90 backdrop-blur">
      <div className="mx-auto flex max-w-6xl items-center justify-between gap-4 px-4 py-3">
        <Logo />
        <nav className="hidden items-center gap-1 md:flex" aria-label="Sections">
          {TABS.map((t) => (
            <NavButton key={t.id} active={tab === t.id} onClick={() => onTab(t.id)} icon={<t.icon className="size-4" />} label={t.label} />
          ))}
        </nav>
        <Wallet />
      </div>
    </header>
  )
}

function NavButton({ active, onClick, icon, label }: { active: boolean; onClick: () => void; icon: ReactNode; label: string }) {
  return (
    <button
      onClick={onClick}
      aria-current={active ? 'page' : undefined}
      className={clsx(
        'inline-flex min-h-10 shrink-0 items-center gap-2 rounded-xl px-3.5 text-sm font-semibold transition-colors',
        active ? 'bg-raised text-ink' : 'text-muted hover:text-ink-2',
      )}
    >
      {icon}
      {label}
    </button>
  )
}

/** Phone navigation: five tabs pinned to the bottom edge, within thumb reach. */
export function BottomNav({ tab, onTab }: { tab: Tab; onTab: (t: Tab) => void }) {
  return (
    <nav
      aria-label="Sections"
      className="fixed inset-x-0 bottom-0 z-40 grid grid-cols-5 border-t border-line bg-bg/95 pb-[env(safe-area-inset-bottom)] backdrop-blur md:hidden"
    >
      {TABS.map((t) => {
        const active = tab === t.id
        return (
          <button
            key={t.id}
            onClick={() => onTab(t.id)}
            aria-current={active ? 'page' : undefined}
            className={clsx('relative flex min-h-[3.75rem] flex-col items-center justify-center gap-1 text-[11px] font-semibold transition-colors', active ? 'text-ink' : 'text-muted')}
          >
            {active && <span className="absolute inset-x-5 top-0 h-0.5 rounded-full bg-accent" aria-hidden />}
            <t.icon className={clsx('size-5', active && 'text-accent')} />
            {t.label}
          </button>
        )
      })}
    </nav>
  )
}
