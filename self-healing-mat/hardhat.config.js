require("@nomicfoundation/hardhat-ethers");
require("@nomicfoundation/hardhat-chai-matchers");
const path = require("path");
const { subtask } = require("hardhat/config");
const { TASK_COMPILE_SOLIDITY_GET_SOLC_BUILD } = require("hardhat/builtin-tasks/task-names");

// Use the solc compiler from npm, so compiling needs no download.
subtask(TASK_COMPILE_SOLIDITY_GET_SOLC_BUILD, async ({ solcVersion }, hre, runSuper) => {
  const pkg = require("solc/package.json");
  if (pkg.version !== solcVersion) return runSuper();
  return {
    compilerPath: path.join(path.dirname(require.resolve("solc")), "soljson.js"),
    isSolcJs: true,
    version: solcVersion,
    longVersion: require("solc").version(),
  };
});

const { PRIVATE_KEY, SEPOLIA_RPC_URL, MAINNET_RPC_URL } = process.env;
const accounts = PRIVATE_KEY ? [PRIVATE_KEY] : [];

module.exports = {
  solidity: {
    version: "0.8.28",
    settings: { optimizer: { enabled: true, runs: 200 }, viaIR: true },
  },
  networks: {
    // LOCAL_BLOCK_MS=4000 npx hardhat node  → blocks keep coming, so cuts visibly heal
    hardhat: { mining: { auto: true, interval: Number(process.env.LOCAL_BLOCK_MS) || 0 } },
    localhost: { url: "http://127.0.0.1:8545" },
    sepolia: { url: SEPOLIA_RPC_URL || "https://ethereum-sepolia-rpc.publicnode.com", accounts },
    mainnet: { url: MAINNET_RPC_URL || "https://ethereum-rpc.publicnode.com", accounts },
  },
};
