import type { Address } from 'viem'
import { getUsdc } from '@/onchain-facts'
import { ARC_CHAIN, IS_MAINNET, NETWORK_LABEL, networkEnv } from '@/lib/network'

export const CHAIN_ID = ARC_CHAIN.id

const env = import.meta.env as Record<string, string | undefined>

function envAddress(value: string | undefined): Address | undefined {
  return value && /^0x[0-9a-fA-F]{40}$/.test(value) ? (value as Address) : undefined
}

const usdcFact = getUsdc(CHAIN_ID)
if (!usdcFact) throw new Error(`USDC is not registered for ${NETWORK_LABEL}`)

export const USDC_ADDRESS = usdcFact.address as Address
export const EURC_ADDRESS = envAddress(IS_MAINNET ? env.VITE_ARC_MAINNET_EURC_ADDRESS : env.VITE_EURC_ADDRESS)
export const FACTORY_ADDRESS = envAddress(networkEnv('FACTORY_ADDRESS'))
export const STABLE_FACTORY_ADDRESS = envAddress(networkEnv('STABLE_FACTORY_ADDRESS'))
/** Multi-hop router that serves both standard and stable pools. */
export const ROUTER_ADDRESS = envAddress(networkEnv('ROUTER_ADDRESS'))
export const LAUNCHPAD_ADDRESS = envAddress(networkEnv('LAUNCHPAD_ADDRESS'))

export const MEME_DECIMALS = 18
export const POOL_FEE_TIERS = [5, 30, 100] as const
export const STABLE_FEE_TIERS = [1, 5] as const
export type PoolKind = 'standard' | 'stable'

/** Constants mirrored from the deployed launchpad. */
export const CURVE_SUPPLY = 800_000_000n * 10n ** 18n
export const TRADE_FEE_BPS = 100n

/** Deployment transaction of the launchpad; its block is the earliest block worth scanning for events. */
export const LAUNCHPAD_DEPLOY_TX = networkEnv('LAUNCHPAD_DEPLOY_TX') as `0x${string}` | undefined

/** True when every contract the app needs is configured for the active network. */
export const CONTRACTS_CONFIGURED =
  !!FACTORY_ADDRESS && !!STABLE_FACTORY_ADDRESS && !!ROUTER_ADDRESS && !!LAUNCHPAD_ADDRESS
