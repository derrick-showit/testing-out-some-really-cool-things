// Claim codes. A code is 16 Crockford base32 characters (80 bits), shown as XXXX-XXXX-XXXX-XXXX.
// It is the seed of a throwaway key: only the key's address is registered on chain.
// The verify page (web/heal.html) has an identical copy of normalize() and codeWallet().
const { ethers } = require("ethers");

const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"; // Crockford: no I, L, O, U
const PREFIX = "self-healing-mat:v1:";

function normalize(input) {
  return String(input)
    .toUpperCase()
    .replace(/O/g, "0")
    .replace(/[IL]/g, "1")
    .replace(/[^0-9A-Z]/g, "");
}

function format(code) {
  return normalize(code).match(/.{1,4}/g).join("-");
}

function isWellFormed(input) {
  const c = normalize(input);
  return c.length === 16 && [...c].every((ch) => ALPHABET.includes(ch));
}

function newCode() {
  const bytes = ethers.randomBytes(16);
  return format([...bytes].map((b) => ALPHABET[b & 31]).join(""));
}

function codeWallet(input) {
  return new ethers.Wallet(ethers.keccak256(ethers.toUtf8Bytes(PREFIX + normalize(input))));
}

/** Signature that sends the code's mat to `to`. digest = contract.claimDigest(to). */
function signClaim(input, digest) {
  return codeWallet(input).signMessage(ethers.getBytes(digest));
}

module.exports = { ALPHABET, normalize, format, isWellFormed, newCode, codeWallet, signClaim };
