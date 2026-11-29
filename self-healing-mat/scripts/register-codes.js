// Register a codes CSV on chain (only code addresses go on chain, never the codes).
//   MAT=0x… CODES=private/codes-1-100.csv npx hardhat run scripts/register-codes.js --network sepolia
const fs = require("fs");
const { ethers } = require("hardhat");

(async () => {
  const { MAT, CODES } = process.env;
  if (!MAT || !CODES) throw new Error("Set MAT (contract address) and CODES (csv path)");
  const rows = fs.readFileSync(CODES, "utf8").trim().split("\n").slice(1).map((l) => l.split(","));
  const mat = await ethers.getContractAt("SelfHealingMat", MAT);
  for (let i = 0; i < rows.length; i += 100) {
    const chunk = rows.slice(i, i + 100);
    const tx = await mat.addCodes(chunk.map((r) => r[3]), chunk.map((r) => BigInt(r[0])));
    const rc = await tx.wait();
    console.log(`registered ${chunk.length} codes (tokens ${chunk[0][0]}–${chunk.at(-1)[0]}), gas ${rc.gasUsed}, tx ${tx.hash}`);
  }
})().catch((e) => { console.error(e); process.exit(1); });
