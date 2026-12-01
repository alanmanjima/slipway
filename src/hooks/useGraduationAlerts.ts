import { useEffect, useRef } from 'react'
import { useAccount } from 'wagmi'
import { toast } from 'sonner'
import { useLaunches } from './useLaunches'

/**
 * Tells you when a coin you hold or created finishes its curve and opens its pool.
 * The first load only records the current state, so nothing fires on page open.
 */
export function useGraduationAlerts() {
  const { address: user } = useAccount()
  const { launches } = useLaunches(100)
  const seen = useRef<Map<string, boolean> | undefined>(undefined)

  useEffect(() => {
    if (launches.length === 0) return
    const previous = seen.current
    const next = new Map<string, boolean>()
    for (const l of launches) {
      next.set(l.token, l.graduated)
      if (!previous || !user) continue
      const mine = l.balance > 0n || l.creator.toLowerCase() === user.toLowerCase()
      if (mine && l.graduated && previous.get(l.token) === false) {
        toast.success(`${l.symbol} graduated. Its pool is open.`)
      }
    }
    seen.current = next
  }, [launches, user])
}
