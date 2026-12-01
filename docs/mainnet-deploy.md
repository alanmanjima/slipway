# Slipway on Arc mainnet

Slipway targets one Arc network per build. The default build is testnet. A mainnet build reads `VITE_NETWORK=mainnet` and the `VITE_ARC_MAINNET_*` addresses from `.env.mainnet`.

Arc Studio does not deploy to, sign for or fund mainnet. You deploy from your own wallet, outside Arc Studio, and you are responsible for every step below.

## Before you start

- [ ] Independent audit of every contract in `contracts/` completed and all findings resolved.
- [ ] Contracts have no owner, pause or upgrade path. A bug found after launch cannot be patched in place.
- [ ] You decided the graduation target (`GRADUATION_TARGET_USDC`). It is the raw USDC amount (6 decimals) a coin raises before it graduates. It must be divisible by 4. Testnet uses 100 USDC (`100000000`).
- [ ] The trade fee (1%, paid to the coin creator) and the pool fee tiers are constants in the contracts. Changing them means editing and re-auditing the contracts.
- [ ] You checked the legal position of a public memecoin launchpad where you and your users live.
- [ ] You have a dedicated RPC endpoint for production. The public endpoint rate-limits.

## Deploy the contracts

The signer is passed on the command line. Use a hardware wallet or an encrypted keystore where you can.

```bash
export PRIVATE_KEY=0x...            # your deployer key, set in your own shell only
export EXPECTED_CHAIN_ID=5042
export USDC_ADDRESS=0x3600000000000000000000000000000000000000
export GRADUATION_TARGET_USDC=...   # your decision, raw 6-decimal units

# 1. Simulate first. This sends nothing.
forge script contracts/script/DeploySlipway.s.sol:DeploySlipway \
  --rpc-url https://rpc.mainnet.arc.io --private-key $PRIVATE_KEY

# 2. Only when the simulation matches what you expect, broadcast.
forge script contracts/script/DeploySlipway.s.sol:DeploySlipway \
  --rpc-url https://rpc.mainnet.arc.io --private-key $PRIVATE_KEY --broadcast
```

The script refuses to run on any chain other than `EXPECTED_CHAIN_ID`, and prints the four addresses.

## Check the deployment

Compare each address with the explorer (https://explorer.arc.io) and read the wiring back:

```bash
cast call <ROUTER>    "cpFactory()(address)"            --rpc-url https://rpc.mainnet.arc.io
cast call <ROUTER>    "stableFactory()(address)"        --rpc-url https://rpc.mainnet.arc.io
cast call <LAUNCHPAD> "factory()(address)"              --rpc-url https://rpc.mainnet.arc.io
cast call <LAUNCHPAD> "usdc()(address)"                 --rpc-url https://rpc.mainnet.arc.io
cast call <LAUNCHPAD> "graduationTargetUsdc()(uint256)" --rpc-url https://rpc.mainnet.arc.io
```

Router `cpFactory` and Launchpad `factory` must both equal your `ArcFactory`.

## Point the app at mainnet

```bash
cp .env.mainnet.example .env.mainnet
# fill in the four addresses and the launchpad deployment transaction hash
bun run dev:mainnet      # local check against mainnet
bun run build:mainnet    # production build into dist/
```

Hosts that build in the cloud need the same variables set in their environment, including `VITE_NETWORK=mainnet`.

Until the addresses are filled in, a mainnet build shows a "not deployed" notice instead of the app screens. The Bridge tab still works.

## After launch

- Do the first pool and first coin yourself with small amounts and read every result back on the explorer.
- Set up your own RPC for the app and for any indexer you add.
- `bun run seed:demo` is testnet only and refuses to run with `VITE_NETWORK=mainnet`.
