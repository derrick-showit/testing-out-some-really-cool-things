const { expect } = require("chai");
const { ethers, network } = require("hardhat");
const { newCode, codeWallet, signClaim, format } = require("../lib/codes");

const pack = (x1, y1, x2, y2) =>
  (BigInt(x1) << 48n) | (BigInt(y1) << 32n) | (BigInt(x2) << 16n) | BigInt(y2);
const mine = (n = 1) => network.provider.send("hardhat_mine", ["0x" + n.toString(16)]);
const decode = (uri) => JSON.parse(Buffer.from(uri.split(",")[1], "base64").toString());

describe("SelfHealingMat", () => {
  let mat, owner, buyer, thief, code;

  beforeEach(async () => {
    [owner, buyer, thief] = await ethers.getSigners();
    mat = await (await ethers.getContractFactory("SelfHealingMat")).deploy(owner.address, 2);
    code = newCode();
    await mat.addCodes([codeWallet(code).address], [37]);
  });

  async function claim(c = code, to = buyer) {
    const sig = await signClaim(c, await mat.claimDigest(to.address));
    return mat.connect(to).claim(to.address, sig);
  }

  it("claims the mat number tied to the code", async () => {
    await expect(claim()).to.emit(mat, "Claimed").withArgs(codeWallet(code).address, buyer.address, 37);
    expect(await mat.ownerOf(37)).to.equal(buyer.address);
    const [id, holder] = await mat.codeStatus(codeWallet(code).address);
    expect(id).to.equal(37n);
    expect(holder).to.equal(buyer.address);
  });

  it("accepts the code typed loosely (lowercase, no dashes, O for 0)", async () => {
    const loose = code.toLowerCase().replace(/-/g, " ").replace(/0/g, "o");
    expect(codeWallet(loose).address).to.equal(codeWallet(code).address);
    expect(format(loose)).to.equal(code);
  });

  it("rejects a reused code, an unknown code, and a revoked code", async () => {
    await claim();
    await expect(claim()).to.be.revertedWithCustomError(mat, "AlreadyClaimed");
    await expect(claim(newCode())).to.be.revertedWithCustomError(mat, "UnknownCode");
    const other = newCode();
    await mat.addCodes([codeWallet(other).address], [38]);
    await mat.revokeCodes([codeWallet(other).address]);
    await expect(claim(other)).to.be.revertedWithCustomError(mat, "UnknownCode");
  });

  it("can't be front-run: a copied signature only ever mints to the original recipient", async () => {
    const sig = await signClaim(code, await mat.claimDigest(buyer.address));
    // thief replays the buyer's signature but names themselves: recovers a different signer
    await expect(mat.connect(thief).claim(thief.address, sig)).to.be.revertedWithCustomError(mat, "UnknownCode");
    // anyone may submit it for the buyer (sponsored gas), and the buyer still gets it
    await mat.connect(thief).claim(buyer.address, sig);
    expect(await mat.ownerOf(37)).to.equal(buyer.address);
  });

  it("only the owner can add codes", async () => {
    await expect(mat.connect(thief).addCodes([thief.address], [1])).to.be.reverted;
  });

  it("cuts heal within healBlocks", async () => {
    await claim();
    await mat.connect(buyer).cut(37, [pack(100, 100, 900, 700), pack(300, 1000, 1500, 200)]);
    let [lines, ages] = await mat.openCuts(37, await ethers.provider.getBlockNumber());
    expect(lines.length).to.equal(2);
    expect(ages.map(Number)).to.deep.equal([0, 0]);
    expect(await mat.svg(37)).to.contain('d="M100 100L900 700"');

    await mine(1);
    [lines, ages] = await mat.openCuts(37, await ethers.provider.getBlockNumber());
    expect(ages.map(Number)).to.deep.equal([1, 1]);
    expect(await mat.svg(37)).to.contain('opacity=".70"');

    await mine(1);
    [lines] = await mat.openCuts(37, await ethers.provider.getBlockNumber());
    expect(lines.length).to.equal(0);
    expect(await mat.svg(37)).to.not.contain("M100 100L900 700");

    const meta = decode(await mat.tokenURI(37));
    expect(meta.name).to.equal("Self-Healing Mat No. 037");
    expect(meta.attributes.find((a) => a.trait_type === "Cuts healed").value).to.equal(2);
  });

  it("only the holder can cut, and cuts must stay on the mat", async () => {
    await claim();
    await expect(mat.connect(thief).cut(37, [pack(0, 0, 10, 10)])).to.be.revertedWithCustomError(mat, "NotMatOwner");
    await expect(mat.connect(buyer).cut(37, [pack(0, 0, 1801, 10)])).to.be.revertedWithCustomError(mat, "BadCut");
    await expect(mat.connect(buyer).cut(37, [])).to.be.revertedWithCustomError(mat, "BadCut");
    await expect(mat.connect(buyer).cut(37, Array(9).fill(pack(0, 0, 1, 1)))).to.be.revertedWithCustomError(mat, "BadCut");
  });

  it("keeps the most recent 8 cuts", async () => {
    // a slow-healing mat, so every cut is still open when we look
    mat = await (await ethers.getContractFactory("SelfHealingMat")).deploy(owner.address, 100);
    await mat.addCodes([codeWallet(code).address], [37]);
    await claim();
    await mat.connect(buyer).cut(37, Array(8).fill(pack(10, 10, 20, 20)));
    await mat.connect(buyer).cut(37, Array(3).fill(pack(30, 30, 40, 40)));
    const [lines, ages] = await mat.openCuts(37, await ethers.provider.getBlockNumber());
    expect(lines.length).to.equal(8);
    expect(lines.slice(0, 3).map((l) => l.map(Number))).to.deep.equal(Array(3).fill([30, 30, 40, 40]));
    expect(lines.slice(3).map((l) => l.map(Number))).to.deep.equal(Array(5).fill([10, 10, 20, 20]));
    expect(ages.map(Number)).to.deep.equal([0, 0, 0, 1, 1, 1, 1, 1]);
    expect(await mat.cutCount(37)).to.equal(11n);
  });

  it("renders unclaimed mats as a preview, and reports gas", async () => {
    expect(await mat.svg(5)).to.contain("No. 005");
    await expect(mat.tokenURI(5)).to.be.revertedWithCustomError(mat, "TokenDoesNotExist");
    const c = await (await claim()).wait();
    const cutTx = await (await mat.connect(buyer).cut(37, [pack(100, 100, 900, 700)])).wait();
    const eightTx = await (await mat.connect(buyer).cut(37, Array(8).fill(pack(1, 2, 3, 4)))).wait();
    const uriGas = await mat.tokenURI.estimateGas(37);
    const svgLen = (await mat.svg(37)).length;
    console.log(`      gas: claim ${c.gasUsed}, 1 cut ${cutTx.gasUsed}, 8 cuts ${eightTx.gasUsed}, tokenURI read ${uriGas}; svg ${svgLen} bytes`);
  });
});
