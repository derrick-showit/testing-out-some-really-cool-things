// Writes sample SVGs of a mat (fresh cuts, half healed, healed) to ./out. Run: npx hardhat run scripts/render-sample.js
const fs = require("fs");
const { ethers, network } = require("hardhat");
const { newCode, codeWallet, signClaim } = require("../lib/codes");
const pack = (a, b, c, d) => (BigInt(a) << 48n) | (BigInt(b) << 32n) | (BigInt(c) << 16n) | BigInt(d);

async function main() {
  const [owner] = await ethers.getSigners();
  const mat = await (await ethers.getContractFactory("SelfHealingMat")).deploy(owner.address, 2);
  const code = newCode();
  await mat.addCodes([codeWallet(code).address], [37]);
  await mat.claim(owner.address, await signClaim(code, await mat.claimDigest(owner.address)));
  await mat.cut(37, [pack(320, 980, 1180, 260), pack(700, 1080, 1460, 820), pack(140, 220, 520, 420)]);
  fs.mkdirSync("out", { recursive: true });
  for (const label of ["fresh", "healing", "healed"]) {
    fs.writeFileSync(`out/mat-${label}.svg`, await mat.svg(37));
    await network.provider.send("evm_mine");
  }
  console.log("wrote out/mat-{fresh,healing,healed}.svg");
}
main();
