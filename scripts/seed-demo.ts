/**
 * Seeds Arc Testnet with demo data: one stable USDC/EURC pool with liquidity and a few launchpad coins with trades.
 * Uses the throwaway testnet key in SEED_PRIVATE_KEY (never printed). Safe to re-run: it skips what already exists.
 *
 *   bun run seed:demo
 */
import { createPublicClient, createWalletClient, erc20Abi, formatUnits, http, parseUnits, type Abi, type Address, type Hash } from 'viem'
import { privateKeyToAccount } from 'viem/accounts'
import { arcTestnet } from 'viem/chains'
import { factoryAbi, launchpadAbi, pairAbi, routerAbi } from '../src/lib/abis'

const env = process.env as Record<string, string | undefined>
if (env.VITE_NETWORK === 'mainnet') throw new Error('seed:demo is testnet only. Refusing to run with VITE_NETWORK=mainnet.')

const need = (name: string): string => {
  const v = env[name]
  if (!v) throw new Error(`${name} is not set`)
  return v
}

const USDC = '0x3600000000000000000000000000000000000000' as Address
const EURC = need('VITE_EURC_ADDRESS') as Address
const STABLE_FACTORY = need('VITE_ARC_STABLE_FACTORY_ADDRESS') as Address
const ROUTER = need('VITE_ARC_ROUTER_ADDRESS') as Address
const LAUNCHPAD = need('VITE_ARC_LAUNCHPAD_ADDRESS') as Address
const ZERO = '0x0000000000000000000000000000000000000000'

const account = privateKeyToAccount(need('SEED_PRIVATE_KEY') as `0x${string}`)
const publicClient = createPublicClient({ chain: arcTestnet, transport: http() })
const wallet = createWalletClient({ account, chain: arcTestnet, transport: http() })

const usdc = (n: string) => parseUnits(n, 6)
const deadline = () => BigInt(Math.floor(Date.now() / 1000) + 1200)

async function send(label: string, address: Address, abi: Abi, functionName: string, args: readonly unknown[]): Promise<Hash> {
  const hash = await wallet.writeContract({ address, abi, functionName, args })
  const receipt = await publicClient.waitForTransactionReceipt({ hash })
  if (receipt.status !== 'success') throw new Error(`${label} reverted (${hash})`)
  console.log(`ok  ${label}`)
  return hash
}

async function balance(token: Address): Promise<bigint> {
  return publicClient.readContract({ address: token, abi: erc20Abi, functionName: 'balanceOf', args: [account.address] })
}

async function allow(token: Address, spender: Address, amount: bigint) {
  const current = await publicClient.readContract({ address: token, abi: erc20Abi, functionName: 'allowance', args: [account.address, spender] })
  if (current < amount) await send(`approve ${spender.slice(0, 8)}`, token, erc20Abi, 'approve', [spender, amount])
}

async function seedPool() {
  const existing = await publicClient.readContract({ address: STABLE_FACTORY, abi: factoryAbi, functionName: 'getPair', args: [USDC, EURC, 1n] })
  let pair = existing
  if (pair === ZERO) {
    await send('create stable USDC/EURC pool', STABLE_FACTORY, factoryAbi, 'createPair', [USDC, EURC, 1n])
    pair = (await publicClient.readContract({ address: STABLE_FACTORY, abi: factoryAbi, functionName: 'getPair', args: [USDC, EURC, 1n] }))
  }
  const supply = await publicClient.readContract({ address: pair, abi: pairAbi, functionName: 'totalSupply' })
  if (supply > 0n) return console.log('skip pool liquidity (already seeded)')
  const amount = usdc('15')
  await allow(USDC, ROUTER, amount + usdc('2'))
  await allow(EURC, ROUTER, amount)
  const min = usdc('14.8')
  await send('add pool liquidity', ROUTER, routerAbi, 'addLiquidity', [pair, amount, amount, min, min, account.address, deadline()])
  const out = (await publicClient.readContract({ address: ROUTER, abi: routerAbi, functionName: 'getAmountsOut', args: [[pair], [USDC, EURC], usdc('1')] }))
  await send('swap 1 USDC to EURC', ROUTER, routerAbi, 'swapExactIn', [[pair], [USDC, EURC], usdc('1'), (out[1] * 99n) / 100n, account.address, deadline()])
}

const COINS = [
  { name: 'Sunrise Cat', symbol: 'SCAT', description: 'A sleepy cat that rises with the sun.', buy: '12' },
  { name: 'Pixel Fox', symbol: 'PFOX', description: 'Eight-bit fox, sixteen-bit ambitions.', buy: '6' },
  { name: 'Blue Orbit', symbol: 'ORBIT', description: 'Circling the same blue dot since day one.', buy: '3' },
  { name: 'Tiny Rocket', symbol: 'TROC', description: 'Small rocket, big runway.', buy: '1.5' },
] as const

async function seedCoins() {
  const length = (await publicClient.readContract({ address: LAUNCHPAD, abi: launchpadAbi, functionName: 'tokensLength' }))
  if (length >= BigInt(COINS.length)) return console.log('skip coins (already seeded)')
  await allow(USDC, LAUNCHPAD, usdc('40'))
  const created: Address[] = []
  for (const c of COINS) {
    await send(`launch ${c.symbol}`, LAUNCHPAD, launchpadAbi, 'createToken', [c.name, c.symbol, c.description, usdc(c.buy), 0n])
    const n = (await publicClient.readContract({ address: LAUNCHPAD, abi: launchpadAbi, functionName: 'tokensLength' }))
    created.push((await publicClient.readContract({ address: LAUNCHPAD, abi: launchpadAbi, functionName: 'tokenAt', args: [n - 1n] })))
  }
  // More activity: a second buy on PFOX and a partial sell on SCAT.
  await send('buy PFOX', LAUNCHPAD, launchpadAbi, 'buy', [created[1], usdc('4'), 0n])
  const held = await balance(created[0])
  await allow(created[0], LAUNCHPAD, held / 4n)
  await send('sell part of SCAT', LAUNCHPAD, launchpadAbi, 'sell', [created[0], held / 4n, 0n])
}

console.log('seed wallet', account.address)
console.log('USDC', formatUnits(await balance(USDC), 6), 'EURC', formatUnits(await balance(EURC), 6))
await seedPool()
await seedCoins()
console.log('done. USDC left', formatUnits(await balance(USDC), 6))
