// Make claim codes, their QR codes, and the list to register on chain.
//   node scripts/make-codes.js --from 1 --count 100 --url https://self-healing.art/heal
// Writes private/codes-<from>-<to>.csv (KEEP SECRET: each code mints a mat) and private/qr/*.svg.
const fs = require("fs");
const path = require("path");
const QRCode = require("qrcode");
const { newCode, codeWallet } = require("../lib/codes");

const arg = (name, dflt) => {
  const i = process.argv.indexOf("--" + name);
  return i > -1 ? process.argv[i + 1] : dflt;
};
const from = Number(arg("from", 1));
const count = Number(arg("count", 100));
const base = arg("url", "https://self-healing.art/heal");

(async () => {
  const dir = path.join(__dirname, "..", "private");
  fs.mkdirSync(path.join(dir, "qr"), { recursive: true });
  const rows = ["token_id,code,url,code_address"];
  for (let id = from; id < from + count; id++) {
    const code = newCode();
    // The code rides in the #fragment, which browsers never send to the server.
    const url = `${base}#code=${code}`;
    rows.push([id, code, url, codeWallet(code).address].join(","));
    const svg = await QRCode.toString(url, { type: "svg", errorCorrectionLevel: "M", margin: 2 });
    fs.writeFileSync(path.join(dir, "qr", `mat-${String(id).padStart(3, "0")}.svg`), svg);
  }
  const file = path.join(dir, `codes-${from}-${from + count - 1}.csv`);
  fs.writeFileSync(file, rows.join("\n") + "\n", { mode: 0o600 });
  console.log(`Wrote ${count} codes to ${path.relative(process.cwd(), file)} and QR codes to private/qr/`);
  console.log("Register them with: CODES=" + path.relative(process.cwd(), file) + " npx hardhat run scripts/register-codes.js --network <net>");
})();
