import { lazy, Suspense, useState } from 'react'
import { motion } from 'framer-motion'
import { BottomNav, Header, type Tab } from '@/components/Header'
import { useGraduationAlerts } from '@/hooks/useGraduationAlerts'
import { Skeleton } from '@/components/ui'
import { CONTRACTS_CONFIGURED } from '@/lib/contracts'
import { IS_MAINNET } from '@/lib/network'

// Each screen loads when its tab opens; the bridge also pulls in Circle's App Kit.
const LaunchpadPanel = lazy(() => import('@/components/LaunchpadPanel').then((m) => ({ default: m.LaunchpadPanel })))
const SwapCard = lazy(() => import('@/components/SwapCard').then((m) => ({ default: m.SwapCard })))
const PoolsPanel = lazy(() => import('@/components/PoolsPanel').then((m) => ({ default: m.PoolsPanel })))
const PortfolioPanel = lazy(() => import('@/components/PortfolioPanel').then((m) => ({ default: m.PortfolioPanel })))
const BridgeCard = lazy(() => import('@/components/BridgeCard').then((m) => ({ default: m.BridgeCard })))

export default function App() {
  const [tab, setTab] = useState<Tab>('launchpad')
  useGraduationAlerts()
  const openCoin = (token: string) => {
    window.history.replaceState(null, '', `?coin=${token.toLowerCase()}`)
    setTab('launchpad')
  }
  const configured = CONTRACTS_CONFIGURED

  return (
    <div className="min-h-dvh pb-28 md:pb-16">
      <Header tab={tab} onTab={setTab} />
      <BottomNav tab={tab} onTab={setTab} />
      <motion.main key={tab} className="mx-auto max-w-6xl px-4 pt-6" initial={{ opacity: 0, y: 8 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.22, ease: [0.25, 0.1, 0.25, 1] }}>
        {!configured && (
          <p className="rounded-2xl border border-down/40 bg-down/10 p-4 text-sm text-down">
            {IS_MAINNET
              ? 'Slipway is not deployed on Arc yet. Deploy the contracts, then set the VITE_ARC_MAINNET_* addresses (see docs/mainnet-deploy.md).'
              : 'Missing contract addresses. Set the VITE_ARC_* values in .env and restart the dev server.'}
          </p>
        )}
        <Suspense fallback={<Skeleton className="mx-auto h-72 max-w-md" />}>
          {configured && tab === 'launchpad' && <LaunchpadPanel onGoSwap={() => setTab('swap')} />}
          {configured && tab === 'swap' && <SwapCard onGoPools={() => setTab('pools')} />}
          {configured && tab === 'pools' && <PoolsPanel />}
          {configured && tab === 'portfolio' && <PortfolioPanel onOpenCoin={openCoin} onGoLaunchpad={() => setTab('launchpad')} onGoPools={() => setTab('pools')} />}
          {tab === 'bridge' && <BridgeCard />}
        </Suspense>
      </motion.main>
    </div>
  )
}
