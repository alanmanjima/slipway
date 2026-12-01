/**
 * wagmi configuration
 * Built with Arc Studio — https://studio.arc.io
 */

import { http, createConfig } from 'wagmi'
import { mainnet } from 'wagmi/chains'
import { arc, arcTestnet, sepolia, baseSepolia, arbitrumSepolia, arbitrum, base } from 'viem/chains'
import { injected } from 'wagmi/connectors'
import { registerChain } from './tracing'

// Pre-register chain RPC URLs so trace events show correct chain names immediately
registerChain(arcTestnet.id, arcTestnet.rpcUrls.default.http[0])
registerChain(arc.id, arc.rpcUrls.default.http[0])

export const config = createConfig({
  chains: [arcTestnet, arc, sepolia, baseSepolia, arbitrumSepolia, base, arbitrum, mainnet], // Arc networks, bridge sources, and Ethereum mainnet (also used for ENS)
  connectors: [injected()],
  transports: {
    [arcTestnet.id]: http(),
    [arc.id]: http(),
    [base.id]: http(),
    [arbitrum.id]: http(),
    // The default Sepolia and Ethereum endpoints block browser requests (CORS), so these use endpoints that allow them.
    [sepolia.id]: http('https://ethereum-sepolia-rpc.publicnode.com'),
    [baseSepolia.id]: http(),
    [arbitrumSepolia.id]: http(),
    [mainnet.id]: http('https://ethereum-rpc.publicnode.com'), // ENS resolution and bridge balances
  },
})
