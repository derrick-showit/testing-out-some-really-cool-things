// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC721} from "solady/src/tokens/ERC721.sol";
import {Ownable} from "solady/src/auth/Ownable.sol";
import {ECDSA} from "solady/src/utils/ECDSA.sol";
import {LibString} from "solady/src/utils/LibString.sol";
import {Base64} from "solady/src/utils/Base64.sol";

/// @title Self-Healing Mat
/// @notice A cutting mat that lives entirely on Ethereum. Its holder can cut it,
///         and every cut heals within `healBlocks` blocks.
///
/// Claiming: each physical purchase comes with a claim code. The code is the seed
/// of a throwaway key pair; only its address is registered here. To claim, the
/// code's key signs the recipient's address, so a claim seen in the mempool can't
/// be copied to another wallet, and the code itself never touches the chain.
contract SelfHealingMat is ERC721, Ownable {
    using LibString for uint256;

    // ─── Configuration ────────────────────────────────────────────────

    /// @notice Number of blocks a cut takes to heal completely.
    uint256 public immutable healBlocks;

    /// @notice Maximum cuts in one transaction, and how many recent cuts are kept.
    uint256 public constant MAX_CUTS = 8;

    /// @notice Mat drawing size, in SVG units. Cut coordinates use the same space.
    uint256 public constant WIDTH = 1800;
    uint256 public constant HEIGHT = 1200;

    // ─── State ────────────────────────────────────────────────────────

    /// @notice Claim-code address => the token id it mints (0 = not a code).
    mapping(address => uint256) public codeToken;

    /// @notice Total cuts ever made on a mat (all of them healed or healing).
    mapping(uint256 => uint256) public cutCount;

    /// @dev tokenId => ring slot => packed cut: x1|y1|x2|y2 (16 bits each) | block (64 bits).
    mapping(uint256 => mapping(uint256 => uint256)) private _cuts;

    uint256 public totalClaimed;

    // ─── Events & errors ──────────────────────────────────────────────

    event CodeAdded(address indexed code, uint256 indexed tokenId);
    event CodeRevoked(address indexed code);
    event Claimed(address indexed code, address indexed to, uint256 indexed tokenId);
    event Cut(uint256 indexed tokenId, uint256 x1, uint256 y1, uint256 x2, uint256 y2);

    error LengthMismatch();
    error InvalidToken();
    error UnknownCode();
    error AlreadyClaimed();
    error NotMatOwner();
    error BadCut();

    constructor(address owner_, uint256 healBlocks_) {
        _initializeOwner(owner_);
        healBlocks = healBlocks_ == 0 ? 1 : healBlocks_;
    }

    function name() public pure override returns (string memory) {
        return "Self-Healing Mat";
    }

    function symbol() public pure override returns (string memory) {
        return "HEAL";
    }

    // ─── Claim codes ──────────────────────────────────────────────────

    /// @notice Register claim codes (by their addresses) and the token id each one mints.
    function addCodes(address[] calldata codes, uint256[] calldata tokenIds) external onlyOwner {
        if (codes.length != tokenIds.length) revert LengthMismatch();
        for (uint256 i; i < codes.length; ++i) {
            if (tokenIds[i] == 0) revert InvalidToken();
            codeToken[codes[i]] = tokenIds[i];
            emit CodeAdded(codes[i], tokenIds[i]);
        }
    }

    /// @notice Cancel unclaimed codes (for example, a refunded order).
    function revokeCodes(address[] calldata codes) external onlyOwner {
        for (uint256 i; i < codes.length; ++i) {
            delete codeToken[codes[i]];
            emit CodeRevoked(codes[i]);
        }
    }

    /// @notice What a code unlocks: its token id (0 if unknown) and that token's owner (0 if unclaimed).
    function codeStatus(address code) external view returns (uint256 tokenId, address holder) {
        tokenId = codeToken[code];
        if (tokenId != 0) holder = _ownerOf(tokenId);
    }

    /// @notice The message a code's key signs to send its mat to `to`.
    function claimDigest(address to) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), block.chainid, to));
    }

    /// @notice Claim a mat. `signature` is the code key's EIP-191 signature of `claimDigest(to)`.
    ///         Anyone can submit it (so gas can be sponsored), but only `to` receives the mat.
    function claim(address to, bytes calldata signature) external returns (uint256 tokenId) {
        address code = ECDSA.recover(ECDSA.toEthSignedMessageHash(claimDigest(to)), signature);
        tokenId = codeToken[code];
        if (tokenId == 0) revert UnknownCode();
        if (_exists(tokenId)) revert AlreadyClaimed();
        _mint(to, tokenId);
        unchecked {
            ++totalClaimed;
        }
        emit Claimed(code, to, tokenId);
    }

    // ─── Cutting ──────────────────────────────────────────────────────

    /// @notice Make up to MAX_CUTS straight cuts. Each is packed as x1<<48 | y1<<32 | x2<<16 | y2.
    function cut(uint256 tokenId, uint256[] calldata cuts) external {
        if (ownerOf(tokenId) != msg.sender) revert NotMatOwner();
        uint256 n = cuts.length;
        if (n == 0 || n > MAX_CUTS) revert BadCut();
        uint256 count = cutCount[tokenId];
        for (uint256 i; i < n; ++i) {
            uint256 c = cuts[i];
            uint256 x1 = (c >> 48) & 0xffff;
            uint256 y1 = (c >> 32) & 0xffff;
            uint256 x2 = (c >> 16) & 0xffff;
            uint256 y2 = c & 0xffff;
            if (c >> 64 != 0 || x1 > WIDTH || x2 > WIDTH || y1 > HEIGHT || y2 > HEIGHT) revert BadCut();
            _cuts[tokenId][count % MAX_CUTS] = (c << 64) | block.number;
            ++count;
            emit Cut(tokenId, x1, y1, x2, y2);
        }
        cutCount[tokenId] = count;
    }

    /// @notice Cuts that haven't fully healed yet, as of `atBlock`.
    function openCuts(uint256 tokenId, uint256 atBlock)
        public
        view
        returns (uint256[4][] memory lines, uint256[] memory ages)
    {
        uint256 count = cutCount[tokenId];
        uint256 kept = count < MAX_CUTS ? count : MAX_CUTS;
        lines = new uint256[4][](kept);
        ages = new uint256[](kept);
        uint256 open;
        for (uint256 i; i < kept; ++i) {
            uint256 p = _cuts[tokenId][(count - 1 - i) % MAX_CUTS];
            uint256 made = p & 0xffffffffffffffff;
            if (atBlock < made || atBlock - made >= healBlocks) continue;
            uint256 c = p >> 64;
            lines[open] = [(c >> 48) & 0xffff, (c >> 32) & 0xffff, (c >> 16) & 0xffff, c & 0xffff];
            ages[open] = atBlock - made;
            ++open;
        }
        assembly {
            mstore(lines, open)
            mstore(ages, open)
        }
    }

    // ─── Rendering ────────────────────────────────────────────────────

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        if (!_exists(tokenId)) revert TokenDoesNotExist();
        (uint256[4][] memory lines,) = openCuts(tokenId, block.number);
        string memory no = _matNo(tokenId);
        string memory json = string.concat(
            '{"name":"Self-Healing Mat No. ',
            no,
            '","description":"A cutting mat that lives on Ethereum. Its holder can cut it, and every cut heals within ',
            healBlocks.toString(),
            healBlocks == 1 ? ' block' : ' blocks',
            '. Between every cut, a space for healing. self-healing.art","attributes":[{"trait_type":"Mat","value":"No. ',
            no,
            '"},{"trait_type":"Cuts healed","display_type":"number","value":',
            (cutCount[tokenId] - lines.length).toString(),
            '},{"trait_type":"Open cuts","display_type":"number","value":',
            lines.length.toString(),
            '}],"image":"data:image/svg+xml;base64,',
            Base64.encode(bytes(svg(tokenId))),
            '"}'
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /// @notice The mat as it looks right now. Works for unclaimed ids too, as a preview.
    function svg(uint256 tokenId) public view returns (string memory) {
        return string.concat(_matBase(), _matText(_matNo(tokenId)), _cutsSvg(tokenId), "</svg>");
    }

    function _matNo(uint256 tokenId) private pure returns (string memory) {
        string memory s = tokenId.toString();
        if (tokenId < 10) return string.concat("00", s);
        if (tokenId < 100) return string.concat("0", s);
        return s;
    }

    /// @dev The mat itself: green field, grid, dots, rulers, angle guides, centre panel.
    function _matBase() private pure returns (string memory) {
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1800 1200" font-family="ui-monospace,Menlo,monospace">'
            '<defs>'
            '<pattern id="d" width="12.5" height="12.5" patternUnits="userSpaceOnUse" x="50" y="50">'
            '<circle cx="6.25" cy="6.25" r="1.3" fill="#f7cc0f" fill-opacity=".55"/></pattern>'
            '<pattern id="g" width="100" height="100" patternUnits="userSpaceOnUse" x="50" y="50">'
            '<path d="M0 0H100M0 0V100" stroke="#f7cc0f" stroke-width="1.6" fill="none"/>'
            '<path d="M50 0V100M0 50H100" stroke="#f7cc0f" stroke-opacity=".35" fill="none"/></pattern>'
            '<pattern id="t" width="25" height="30" patternUnits="userSpaceOnUse" x="50">'
            '<path d="M0 0V9M12.5 0V5" stroke="#f7cc0f" stroke-width="1.4"/></pattern>'
            '<pattern id="T" width="100" height="30" patternUnits="userSpaceOnUse" x="50">'
            '<path d="M0 0V20M50 0V13" stroke="#f7cc0f" stroke-width="1.6"/></pattern>'
            '</defs>'
            '<rect width="1800" height="1200" rx="10" fill="#008069"/>',
            '<rect x="50" y="50" width="1700" height="1100" fill="url(#d)"/>'
            '<rect x="50" y="50" width="1700" height="1100" fill="url(#g)"/>'
            '<rect x="50" y="50" width="1700" height="1100" fill="none" stroke="#f7cc0f" stroke-width="2.5"/>'
            // rulers: top, bottom, left, right
            '<g><rect x="50" y="18" width="1700" height="30" fill="url(#t)"/><rect x="50" y="18" width="1700" height="30" fill="url(#T)"/></g>'
            '<g transform="matrix(1 0 0 -1 0 1200)"><rect x="50" y="18" width="1700" height="30" fill="url(#t)"/><rect x="50" y="18" width="1700" height="30" fill="url(#T)"/></g>'
            '<g transform="matrix(0 1 1 0 0 0)"><rect x="50" y="18" width="1100" height="30" fill="url(#t)"/><rect x="50" y="18" width="1100" height="30" fill="url(#T)"/></g>'
            '<g transform="matrix(0 1 -1 0 1800 0)"><rect x="50" y="18" width="1100" height="30" fill="url(#t)"/><rect x="50" y="18" width="1100" height="30" fill="url(#T)"/></g>',
            // angle guides
            '<g stroke="#f7cc0f" stroke-width="2" fill="none">'
            '<path d="M50 1150L650 550M1050 50L750 350"/>'
            '<path d="M50 1150L750 450M1550 250L1150 450" stroke-dasharray="14 10" stroke-width="1.6"/>'
            '<path d="M50 1150L650 750M1550 150L950 450"/></g>'
            // centre panel
            '<g stroke="#f7cc0f" stroke-width="2" fill="#008069">'
            '<rect x="250" y="450" width="1300" height="300"/>'
            '<path d="M250 650H1550M290 700H1510M900 450V650" fill="none"/>'
            '<rect x="290" y="490" width="570" height="115" fill="url(#d)"/>'
            '<rect x="940" y="490" width="570" height="115" fill="url(#d)"/>'
            '<path d="M640 490V605M1290 490V605" fill="none"/></g>'
        );
    }

    /// @dev Brand panel and words. Numbers along the top ruler.
    function _matText(string memory no) private pure returns (string memory s) {
        for (uint256 i = 1; i < 15; ++i) {
            s = string.concat(s, '<text x="', (50 + i * 100).toString(), '" y="64" font-size="13" text-anchor="middle">', i.toString(), "</text>");
        }
        s = string.concat(
            '<g fill="#f7cc0f">',
            s,
            '<rect x="1551" y="51" width="198" height="298" fill="#008069" stroke="#f7cc0f" stroke-width="2"/>'
            '<ellipse cx="1650" cy="110" rx="82" ry="30" fill="none" stroke="#f7cc0f" stroke-width="2"/>'
            '<text x="1650" y="118" font-family="Georgia,serif" font-style="italic" font-size="24" text-anchor="middle">Self-Healing</text>'
            '<text x="1650" y="170" font-size="10" text-anchor="middle" letter-spacing="1">CUSTOM CRAFT CUTTING MAT</text>'
            '<text x="1650" y="188" font-size="10" text-anchor="middle" letter-spacing="1">LIVES ON ETHEREUM</text>'
            '<text x="1650" y="245" font-size="30" text-anchor="middle" letter-spacing="3">No. ',
            no,
            '</text>'
            '<path d="M1551 280H1749M1650 280V349M1551 315H1749" stroke="#f7cc0f" stroke-width="2"/>'
            '<g font-size="16" text-anchor="middle" letter-spacing="2"><text x="1600" y="304">CREATED</text><text x="1700" y="304">BUILT ON</text>'
            '<text x="1600" y="339">BY HAND</text><text x="1700" y="339">ETHEREUM</text></g>'
            '<text x="62" y="604" font-size="14" letter-spacing="3">BETWEEN EVERY CUT</text>'
            '<text x="1738" y="604" font-size="14" letter-spacing="3" text-anchor="end">SPACE FOR HEALING</text>'
            '<text x="1738" y="1134" font-size="13" letter-spacing="3" text-anchor="end">SELF-HEALING.ART</text>'
            "</g>"
        );
    }

    /// @dev Open cuts: a dark slit with a pale edge, thinning and fading as it heals.
    function _cutsSvg(uint256 tokenId) private view returns (string memory s) {
        (uint256[4][] memory lines, uint256[] memory ages) = openCuts(tokenId, block.number);
        for (uint256 i; i < lines.length; ++i) {
            uint256 left = healBlocks - ages[i]; // blocks until healed, >= 1
            uint256 opacity = 40 + (left * 60) / healBlocks; // percent: 100 when fresh, fading toward 40
            string memory d = string.concat(
                "M", lines[i][0].toString(), " ", lines[i][1].toString(),
                "L", lines[i][2].toString(), " ", lines[i][3].toString()
            );
            s = string.concat(
                s,
                '<g stroke-linecap="round" opacity="', opacity < 100 ? string.concat(".", opacity < 10 ? "0" : "", opacity.toString()) : "1",
                '"><path d="', d, '" stroke="#04382e" stroke-width="', (2 + (6 * left) / healBlocks).toString(),
                '"/><path d="', d, '" stroke="#7fd6c2" stroke-width="1.2" transform="translate(0 2)"/></g>'
            );
        }
    }
}
