# Self-Healing Mat

A cutting mat that lives entirely on Ethereum. Buyers of a physical Self-Healing mat get a claim code, mint the on-chain twin of their mat, and can cut it. Every cut heals within a block or two.

- `contracts/SelfHealingMat.sol`: ERC-721. The art is SVG drawn by the contract on every read (no IPFS, no server). Cuts are stored with the block they were made in; the renderer fades them out and drops them after `healBlocks` blocks.
- `web/heal.html`: one self-contained page. Verifies the code, mints, and lets the holder cut, all on the same page. It reads the mat from the chain every block.
- `lib/codes.js`: claim-code format and key derivation (shared by the scripts and tests; the page has an identical copy).
- `scripts/`: deploy, make codes + QR codes, register codes, render sample SVGs.

## How claim codes work

A code (`XXXX-XXXX-XXXX-XXXX`, 80 random bits) is the seed of a throwaway key pair. Only the key's **address** goes on chain, mapped to the mat number it mints. To claim, the page signs the buyer's wallet address with the code's key, right in the browser, and the contract checks the signature. So:

- the code itself never leaves the buyer's device, and is never on chain;
- a claim sitting in the mempool can't be copied to a different wallet;
- each code mints exactly one mat, the number you assign (Mat No. 37 → token 37);
- `revokeCodes` cancels a code (a refund, a lost card).

The QR code links to `https://self-healing.art/heal#code=…`. The code is in the `#fragment`, which browsers never send to a server, so it doesn't land in logs or analytics.

## Run it

```sh
npm install
npx hardhat test                 # 9 tests: claims, front-running, revocation, cutting, healing, gas
npx hardhat run scripts/render-sample.js   # out/mat-{fresh,healing,healed}.svg
```

Local end to end (blocks every 4 s, so you can watch cuts heal):

```sh
LOCAL_BLOCK_MS=4000 npx hardhat node
npx hardhat run scripts/deploy.js --network localhost
node scripts/make-codes.js --from 1 --count 3 --url http://127.0.0.1:8080/heal.html
MAT=<address> CODES=private/codes-1-3.csv npx hardhat run scripts/register-codes.js --network localhost
cd web && python3 -m http.server 8080      # set CONFIG in heal.html to the local chain first
```

## Ship it (Sepolia first, then mainnet)

1. **Deploy.** `PRIVATE_KEY=… HEAL_BLOCKS=2 npx hardhat run scripts/deploy.js --network sepolia` (add `OWNER=0x…` to make another wallet the owner, such as a hardware wallet or multisig).
2. **Make codes.** `node scripts/make-codes.js --from 1 --count 100`. This writes `private/codes-1-100.csv` and `private/qr/mat-001.svg …`. **`private/` is git-ignored: anyone holding a code can mint that mat.** Print each QR on the card that ships with that numbered mat.
3. **Register codes.** `PRIVATE_KEY=… MAT=0x… CODES=private/codes-1-100.csv npx hardhat run scripts/register-codes.js --network sepolia`.
4. **Host the page.** Fill in `CONFIG` at the top of `web/heal.html` (contract, chain id 1 or 11155111, RPC, explorer), or set `window.SELF_HEALING_CONFIG` before the script. On the Next.js site, the quickest route is `public/heal/index.html`, which serves it at `/heal`. Port it to a React route later if you want it to share the site's header and fonts.
5. Repeat on mainnet with `--network mainnet` and the mainnet `CONFIG`.

## Costs (measured on a local chain)

| Action | Gas | At 1 gwei / 5 gwei |
| --- | --- | --- |
| Claim (mint) | ~101k | ~0.0001 / 0.0005 ETH |
| One cut | ~72k | ~0.00007 / 0.00036 ETH |
| Eight cuts, one transaction | ~215k | ~0.0002 / 0.0011 ETH |
| Register 100 codes | ~2.3M | ~0.0023 / 0.012 ETH |

Reading `tokenURI` costs about 1M gas, but reads are free; the SVG is ~6 KB.

## Behaviour notes

- Heal time is in blocks, fixed at deploy (`healBlocks`). Ethereum makes a block every 12 s, so with `2` a cut is fully open for one block, half-healed the next, then gone: about 12–24 s.
- The 8 most recent cuts are kept; a cut is ≤ 8 per transaction. `cutCount` keeps the lifetime total, shown as the "Cuts healed" trait.
- Marketplaces cache images, so they'll usually show the mat healed. The live view is the heal page: `/heal#mat=37` shows any mat to anyone.
- Phones that scan the QR in a normal browser get "Open in MetaMask / Coinbase Wallet" links that carry the code along.

## Ideas for next

- **Gasless claims**: `claim(to, sig)` accepts submissions from anyone, so a small relayer could pay the mint gas for buyers.
- **WalletConnect** for more mobile wallets (needs a project id from Reown).
- **ABX Stamp holders** (on Base) get a slower-healing ink: your server checks the stamp on Base and signs a flag the Ethereum contract verifies.
