import { useCallback, useState } from 'react'
import type { Abi, Address, Hash } from 'viem'
import { erc20Abi } from 'viem'
import { useAccount, usePublicClient, useSwitchChain, useWalletClient } from 'wagmi'
import { useQueryClient } from '@tanstack/react-query'
import { toast } from 'sonner'
import { CHAIN_ID } from '@/lib/contracts'
import { parseTxError } from '@/lib/format'

export interface WriteRequest {
  address: Address
  abi: Abi
  functionName: string
  args?: readonly unknown[]
}

export interface TxContext {
  write: (label: string, request: WriteRequest) => Promise<Hash>
  approve: (token: Address, spender: Address, amount: bigint) => Promise<void>
}

export type TxPhase = 'idle' | 'wallet' | 'confirming'

/**
 * Runs one or more wallet transactions in order, waiting for each receipt.
 * Phases come from the real wallet and receipt calls, never from timers.
 */
export function useTx() {
  const { address, chainId } = useAccount()
  const { data: walletClient } = useWalletClient({ chainId: CHAIN_ID })
  const publicClient = usePublicClient({ chainId: CHAIN_ID })
  const { switchChainAsync } = useSwitchChain()
  const queryClient = useQueryClient()
  const [phase, setPhase] = useState<TxPhase>('idle')
  const [label, setLabel] = useState('')
  const [lastHash, setLastHash] = useState<Hash | undefined>()

  const run = useCallback(
    async (job: (ctx: TxContext) => Promise<void>, successMessage: string): Promise<boolean> => {
      if (!address || !publicClient) return false
      try {
        if (chainId !== CHAIN_ID) await switchChainAsync({ chainId: CHAIN_ID })
        if (!walletClient) throw new Error('Wallet not ready. Try again.')
        const send = async (stepLabel: string, request: WriteRequest): Promise<Hash> => {
          setLabel(stepLabel)
          setPhase('wallet')
          const hash = await walletClient.writeContract({
            account: address,
            chain: null,
            address: request.address,
            abi: request.abi,
            functionName: request.functionName,
            args: request.args,
          })
          setLastHash(hash)
          setPhase('confirming')
          const receipt = await publicClient.waitForTransactionReceipt({ hash })
          if (receipt.status !== 'success') throw new Error('Transaction reverted')
          return hash
        }
        const ctx: TxContext = {
          write: send,
          approve: async (token, spender, amount) => {
            const allowance = await publicClient.readContract({
              address: token,
              abi: erc20Abi,
              functionName: 'allowance',
              args: [address, spender],
            })
            if (allowance >= amount) return
            await send('Approve token', { address: token, abi: erc20Abi, functionName: 'approve', args: [spender, amount] })
          },
        }
        await job(ctx)
        toast.success(successMessage)
        await queryClient.invalidateQueries()
        return true
      } catch (error) {
        const message = parseTxError(error)
        if (message) toast.error(message)
        return false
      } finally {
        setPhase('idle')
        setLabel('')
      }
    },
    [address, chainId, publicClient, queryClient, switchChainAsync, walletClient],
  )

  return { run, phase, label, lastHash, busy: phase !== 'idle' }
}
