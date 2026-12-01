import { ConnectKitButton } from 'connectkit'
import { useAccount } from 'wagmi'
import { Button } from './ui'
import type { TxPhase } from '@/hooks/useTx'

export function TxButton({
  label,
  onClick,
  disabled,
  phase,
  stepLabel,
  variant = 'primary',
  className,
}: {
  label: string
  onClick: () => void
  disabled?: boolean
  phase: TxPhase
  stepLabel?: string
  variant?: 'primary' | 'buy' | 'sell'
  className?: string
}) {
  const { isConnected } = useAccount()
  if (!isConnected) {
    return (
      <ConnectKitButton.Custom>
        {({ show }) => (
          <Button onClick={show} className={className ?? 'w-full'}>
            Connect wallet
          </Button>
        )}
      </ConnectKitButton.Custom>
    )
  }
  const text = phase === 'wallet' ? `Confirm in wallet${stepLabel ? ` · ${stepLabel}` : ''}` : phase === 'confirming' ? `Confirming${stepLabel ? ` · ${stepLabel}` : ''}` : label
  return (
    <Button onClick={onClick} disabled={disabled} loading={phase !== 'idle'} variant={variant} className={className ?? 'w-full'}>
      {text}
    </Button>
  )
}
