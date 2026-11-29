// Deploy the mat.  HEAL_BLOCKS=2 npx hardhat run scripts/deploy.js --network sepolia
const { ethers } = require("hardhat");

(async () => {
  const [deployer] = await ethers.getSigners();
  const owner = process.env.OWNER || deployer.address;
  const healBlocks = Number(process.env.HEAL_BLOCKS || 2);
  const mat = await (await ethers.getContractFactory("SelfHealingMat")).deploy(owner, healBlocks);
  await mat.waitForDeployment();
  const net = await ethers.provider.getNetwork();
  console.log(`SelfHealingMat deployed to ${await mat.getAddress()} on chain ${net.chainId} (owner ${owner}, heals in ${healBlocks} blocks)`);
})().catch((e) => { console.error(e); process.exit(1); });
