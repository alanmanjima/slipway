import { arc, arcTestnet } from 'viem/chains'

const env = import.meta.env as Record<string, string | undefined>

export type NetworkKey = 'testnet' | 'mainnet'

/** The app targets one Arc network per build. Testnet unless a mainnet build sets VITE_NETWORK=mainnet. */
export const NETWORK: NetworkKey = env.VITE_NETWORK === 'mainnet' ? 'mainnet' : 'testnet'
export const IS_MAINNET = NETWORK === 'mainnet'

export const ARC_CHAIN = IS_MAINNET ? arc : arcTestnet
export const NETWORK_LABEL = IS_MAINNET ? 'Arc' : 'Arc Testnet'

/** Chain identifier used by Circle's App Kit for the Arc destination. */
export const KIT_ARC_CHAIN = IS_MAINNET ? 'Arc' : 'Arc_Testnet'

/** Reads an env value for the active network: VITE_ARC_MAINNET_<name> on mainnet, VITE_ARC_<name> on testnet. */
export function networkEnv(name: string): string | undefined {
  return env[IS_MAINNET ? `VITE_ARC_MAINNET_${name}` : `VITE_ARC_${name}`]
}
