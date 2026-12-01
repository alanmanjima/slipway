# Slipway

Slipway is a pump.fun style memecoin launchpad on Arc Testnet, with Uniswap style liquidity pools, a swap screen, a portfolio view and a USDC bridge. It is an early testnet demo.

Built with [Arc Studio](https://studio.arc.io)

Live app: https://arc-studio-e1b4b96d8d67478da76fee9c.vercel.app/

## How it works

- Anyone can launch a coin. Every coin has a fixed supply of 1,000,000,000.
- A new coin trades on a bonding curve priced in USDC. It starts at a market cap of about $25.
- When $100 of USDC has been raised, the coin graduates at about a $625 market cap. Trading then moves to a liquidity pool, and the pool's liquidity tokens are sent to a dead address, so the liquidity cannot be withdrawn.
- The coin's creator earns 1% of every trade on the curve and can claim it from the Launchpad.

## Features

- **Launchpad**: live bonding curves with graduation progress, search and sorting, a spotlight coin, and a recent activity feed.
- **Coin detail**: bonding curve chart with each trade plotted on it, buy and sell, recent trades, and a copy button for the contract address. Coins that copy a well-known ticker are blocked at launch, and coins that look like imitations are flagged.
- **Swap**: finds the best route across pools, up to three hops, with price impact, slippage control, and a confirmation step when the impact is high.
- **Pools**: Uniswap style pools with add and remove liquidity. Stable pools charge 0.01% or 0.05%. Standard pools charge 0.05%, 0.3% or 1%. A graduated coin gets a Standard pool at 0.3%.
- **Portfolio**: the coins you hold, your liquidity positions, your launches and your claimable creator fees.
- **Bridge**: move USDC into Arc through Circle's forwarding service, so you do not need gas on Arc. Testnet sources are Ethereum Sepolia, Base Sepolia and Arbitrum Sepolia.

## Network and tokens

- Network: Arc Testnet (chain ID 5042002).
- USDC: `0x3600000000000000000000000000000000000000` (6 decimals; USDC is also the gas token on Arc)
- EURC: `0x89B50855Aa3bE2F677cD6303Cec089B5F319D72a`

### Deployed testnet contracts

| Contract | Address |
| --- | --- |
| ArcFactory (standard pools) | `0x60af2fdb4a27d6d7d16008f082909488697c9429` |
| ArcStableFactory (stable pools) | `0x8b528b74da2920f02c614c42695d9ddcf6fd606a` |
| ArcRouterV2 (swaps and liquidity) | `0x2da19559d5fb5abc69fdf0b7415eed334b862989` |
| ArcLaunchpad | `0x3be5ca8fc4f131222a94897e39d9c52c169c6877` |

None of these contracts has an owner, pause switch or upgrade path.

## Tech stack

- Frontend: React 18, Vite, TypeScript, Tailwind CSS, Framer Motion
- Wallet and chain access: wagmi v2, viem v2, ConnectKit, TanStack Query
- Bridge: Circle App Kit
- Contracts: Solidity 0.8.28, OpenZeppelin 5, Foundry
- Tooling: Bun, oxlint, Vercel for hosting

## Run it locally

Prerequisite: [Bun](https://bun.sh). You also need a browser wallet extension (such as MetaMask) and some Arc Testnet USDC from the [Circle faucet](https://faucet.circle.com).

```bash
bun install
cp env.example .env     # then fill in the contract addresses from the table above
bun run dev
```

The app opens on http://localhost:5173. Restart the dev server after you change `.env`.

### Environment variables

All variables are listed in `env.example`. Every value there is a placeholder; never commit your real `.env`.

- `VITE_ARC_FACTORY_ADDRESS`, `VITE_ARC_STABLE_FACTORY_ADDRESS`, `VITE_ARC_ROUTER_ADDRESS`, `VITE_ARC_LAUNCHPAD_ADDRESS`: contract addresses.
- `VITE_ARC_LAUNCHPAD_DEPLOY_TX`: hash of the transaction that deployed the launchpad, used to bound history scans.
- `VITE_EURC_ADDRESS`: optional EURC address for the pool shortcut.
- `VITE_NETWORK`: optional, leave blank for testnet.
- `SEED_PRIVATE_KEY`: optional, only for `bun run seed:demo`. Use a throwaway testnet key.

### Other commands

```bash
bun run build            # production build into dist/
bun run check            # lint and typecheck
bun run contracts:build  # forge build
bun run contracts:test   # forge test
bun run seed:demo        # create demo pools and coins on testnet with your throwaway key
```

The contract tests need the Foundry standard library, which is not stored in this repository: run `forge install foundry-rs/forge-std` once first.

## Status

Slipway is **testnet only** and an **early demo**.

- The coins, curves and pools you see in the live app hold test data with small values. They were created for demonstration with a throwaway test wallet.
- Onchain activity history is still thin: the Activity feed and trade lists only read recent blocks plus what your own browser has seen.
- The contracts have been through automated review and a test suite, but this repository contains no independent audit. Because they have no owner or upgrade path, a bug cannot be patched in place.
- A mainnet build mode and a deploy script exist, but nothing has been deployed to mainnet. See `docs/mainnet-deploy.md`. Do not deploy to mainnet without an independent audit.
- Wallets: browser extension wallets only for now.
