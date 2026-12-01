// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {MemeToken} from "./MemeToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Minimal order-insensitive factory interface used by the launchpad.
interface IArcFactory {
    /// @notice Resolve a token pair at the given fee tier.
    function getPair(address tokenA, address tokenB, uint256 feeBps) external view returns (address);
    /// @notice Create a token pair at the given fee tier.
    function createPair(address tokenA, address tokenB, uint256 feeBps) external returns (address);
    /// @notice Return whether this factory deployed the pool.
    function isPair(address pair) external view returns (bool);
}

/// @notice Minimal pair interface used to initialize permanently locked liquidity.
interface IArcPair {
    /// @notice Recover balances not recorded as reserves.
    function skim(address to) external;
    /// @notice Mint LP shares against prepaid balances.
    function mint(address to) external returns (uint256);
    /// @notice Return issued LP supply.
    function totalSupply() external view returns (uint256);
}

/// @notice USDC virtual-reserve launchpad with creator-only trading fees and permanently locked graduation liquidity.
/// @dev Standard, non-rebasing ERC-20s only. USDC is supplied by the constructor, never hardcoded.
contract ArcLaunchpad is ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant TOTAL_SUPPLY = 1_000_000_000e18;
    uint256 public constant CURVE_SUPPLY = 800_000_000e18;
    uint256 public constant RESERVED = 200_000_000e18;
    uint256 public constant INITIAL_VIRTUAL_TOKENS = 1_000_000_000e18;
    uint256 public constant TRADE_FEE_BPS = 100;
    uint256 public constant POOL_FEE_BPS = 30;
    uint256 public constant MAX_NAME_LENGTH = 32;
    uint256 public constant MAX_SYMBOL_LENGTH = 10;
    uint256 public constant MAX_DESCRIPTION_LENGTH = 280;

    IERC20 public immutable usdc;
    IArcFactory public immutable factory;
    uint256 public immutable graduationTargetUsdc;

    struct Curve {
        address creator;
        uint256 virtualUsdc;
        uint256 virtualTokens;
        uint256 realUsdc;
        bool graduated;
        address pair;
        uint256 createdAt;
        string description;
    }

    struct BuyQuote {
        uint256 tokensOut;
        uint256 fee;
        uint256 usdcUsed;
        uint256 newVu;
        uint256 newVt;
    }

    mapping(address => Curve) private _curves;
    mapping(address => uint256) public creatorFees;
    address[] private _tokens;
    // EIP-161 starts a newly deployed contract's CREATE nonce at one.
    // This contract's only CREATE operation is the MemeToken deployment in createToken.
    uint64 private _tokenNonce = 1;

    error InvalidConfiguration();
    error InvalidMetadata();
    error UnknownToken();
    error AlreadyGraduated();
    error ZeroAmount();
    error Slippage();
    error InsufficientReserves();
    error InvalidPair();
    error AddressPredictionFailed();
    error NoFees();

    event TokenCreated(address indexed token, address indexed creator, string name, string symbol, address pair);
    event Trade(address indexed token, address indexed trader, bool isBuy, uint256 usdcAmount, uint256 tokenAmount, uint256 fee, uint256 virtualUsdc, uint256 virtualTokens);
    event Graduated(address indexed token, address indexed pair, uint256 usdcLP, uint256 tokensLP);
    event CreatorFeesClaimed(address indexed creator, uint256 amount);

    constructor(address usdc_, address factory_, uint256 graduationTargetUsdc_) {
        if (usdc_ == address(0) || factory_ == address(0) || usdc_ == factory_
            || usdc_.code.length == 0 || factory_.code.length == 0
            || graduationTargetUsdc_ == 0 || graduationTargetUsdc_ % 4 != 0
            || graduationTargetUsdc_ / 4 > uint256(type(uint112).max) / 5) revert InvalidConfiguration();
        usdc = IERC20(usdc_);
        factory = IArcFactory(factory_);
        graduationTargetUsdc = graduationTargetUsdc_;
    }

    /// @notice Create a fixed-supply memecoin, its graduation pool and optionally an initial purchase by the creator.
    /// @dev Predicts the next CREATE address to resolve the immutable token/pair circular dependency.
    function createToken(string calldata name, string calldata symbol, string calldata description, uint256 initialBuyUsdc, uint256 minTokensOut)
        external nonReentrant returns (address token)
    {
        if (bytes(name).length == 0 || bytes(name).length > MAX_NAME_LENGTH
            || bytes(symbol).length == 0 || bytes(symbol).length > MAX_SYMBOL_LENGTH
            || bytes(description).length > MAX_DESCRIPTION_LENGTH) revert InvalidMetadata();
        token = _nextTokenAddress();
        ++_tokenNonce;
        address pair = factory.getPair(token, address(usdc), POOL_FEE_BPS);
        if (pair == address(0)) pair = factory.createPair(token, address(usdc), POOL_FEE_BPS);
        if (!factory.isPair(pair) || IArcPair(pair).totalSupply() != 0) revert InvalidPair();
        address deployed = address(new MemeToken(name, symbol, pair));
        if (deployed != token) revert AddressPredictionFailed();
        Curve storage c = _curves[token];
        c.creator = msg.sender;
        c.virtualUsdc = graduationTargetUsdc / 4;
        c.virtualTokens = INITIAL_VIRTUAL_TOKENS;
        c.pair = pair;
        c.createdAt = block.timestamp;
        c.description = description;
        _tokens.push(token);
        emit TokenCreated(token, msg.sender, name, symbol, pair);
        if (initialBuyUsdc != 0) _buy(token, c, initialBuyUsdc, minTokensOut);
        else if (minTokensOut != 0) revert Slippage();
    }

    /// @notice Buy curve tokens with up to `usdcIn` raw USDC; the final buy pulls only the gross amount needed to graduate.
    function buy(address token, uint256 usdcIn, uint256 minTokensOut) external nonReentrant returns (uint256 tokensOut) {
        Curve storage c = _active(token);
        return _buy(token, c, usdcIn, minTokensOut);
    }

    /// @notice Sell tokens to the curve for net raw USDC; output fee accrues exclusively to the token creator.
    function sell(address token, uint256 tokensIn, uint256 minUsdcOut) external nonReentrant returns (uint256 usdcOut) {
        Curve storage c = _active(token);
        uint256 fee;
        uint256 newVu;
        (usdcOut, fee, newVu) = _sellQuote(c, tokensIn);
        if (usdcOut < minUsdcOut) revert Slippage();
        uint256 gross = usdcOut + fee;
        c.virtualTokens += tokensIn;
        c.virtualUsdc = newVu;
        c.realUsdc -= gross;
        creatorFees[c.creator] += fee;
        IERC20(token).safeTransferFrom(msg.sender, address(this), tokensIn);
        usdc.safeTransfer(msg.sender, usdcOut);
        emit Trade(token, msg.sender, false, usdcOut, tokensIn, fee, c.virtualUsdc, c.virtualTokens);
    }

    /// @notice Withdraw all USDC trading fees and skimmed USDC attributed to the caller as creator.
    function claimCreatorFees() external nonReentrant {
        uint256 amount = creatorFees[msg.sender];
        if (amount == 0) revert NoFees();
        creatorFees[msg.sender] = 0;
        usdc.safeTransfer(msg.sender, amount);
        emit CreatorFeesClaimed(msg.sender, amount);
    }

    /// @notice Return the complete curve record; token name and symbol are available on the token itself.
    function getCurve(address token) external view returns (Curve memory) {
        return _known(token);
    }

    /// @notice Quote tokens, creator fee, and actual gross USDC used, including graduation clamping.
    function quoteBuy(address token, uint256 usdcIn) external view returns (uint256 tokensOut, uint256 fee, uint256 usdcUsed) {
        BuyQuote memory q = _buyQuote(_active(token), usdcIn);
        return (q.tokensOut, q.fee, q.usdcUsed);
    }

    /// @notice Quote net USDC output and creator fee for an exact token sale.
    function quoteSell(address token, uint256 tokensIn) external view returns (uint256 usdcOut, uint256 fee) {
        (usdcOut, fee,) = _sellQuote(_active(token), tokensIn);
    }

    /// @notice Return the curve's raw USDC spot price per 1e18 token units, rounded down.
    function spotPrice(address token) external view returns (uint256) {
        Curve storage c = _known(token);
        return Math.mulDiv(c.virtualUsdc, 1e18, c.virtualTokens);
    }

    /// @notice Return funding progress in basis points; completed curves remain at 10000 after LP migration.
    function progressBps(address token) external view returns (uint256) {
        Curve storage c = _known(token);
        return c.graduated ? 10000 : Math.mulDiv(c.realUsdc, 10000, graduationTargetUsdc);
    }

    /// @notice Return the number of tokens created by this launchpad.
    function tokensLength() external view returns (uint256) {
        return _tokens.length;
    }

    /// @notice Return the token at a zero-based index; an out-of-range index reverts.
    function tokenAt(uint256 i) external view returns (address) {
        return _tokens[i];
    }

    function _buy(address token, Curve storage c, uint256 usdcIn, uint256 minTokensOut) private returns (uint256) {
        BuyQuote memory q = _buyQuote(c, usdcIn);
        if (q.tokensOut < minTokensOut) revert Slippage();
        c.virtualUsdc = q.newVu;
        c.virtualTokens = q.newVt;
        c.realUsdc += q.usdcUsed - q.fee;
        creatorFees[c.creator] += q.fee;
        bool finishing = q.newVu == (graduationTargetUsdc / 4) * 5;
        if (finishing) c.graduated = true;
        usdc.safeTransferFrom(msg.sender, address(this), q.usdcUsed);
        IERC20(token).safeTransfer(msg.sender, q.tokensOut);
        emit Trade(token, msg.sender, true, q.usdcUsed, q.tokensOut, q.fee, q.newVu, q.newVt);
        if (finishing) _graduate(token, c);
        return q.tokensOut;
    }

    function _buyQuote(Curve storage c, uint256 usdcIn) private view returns (BuyQuote memory q) {
        if (c.graduated) revert AlreadyGraduated();
        if (usdcIn == 0) revert ZeroAmount();
        uint256 needed = (graduationTargetUsdc / 4) * 5 - c.virtualUsdc;
        q.usdcUsed = usdcIn;
        q.fee = Math.mulDiv(usdcIn, TRADE_FEE_BPS, 10000);
        uint256 net = usdcIn - q.fee;
        if (net >= needed) {
            // Minimal gross g with g - floor(g / 100) == needed.
            q.usdcUsed = needed + (needed - 1) / 99;
            q.fee = q.usdcUsed - needed;
            net = needed;
        }
        q.newVu = c.virtualUsdc + net;
        q.newVt = _virtualTokens(q.newVu);
        q.tokensOut = c.virtualTokens - q.newVt;
        if (q.tokensOut == 0) revert ZeroAmount();
    }

    function _sellQuote(Curve storage c, uint256 tokensIn) private view returns (uint256 usdcOut, uint256 fee, uint256 newVu) {
        if (tokensIn == 0) revert ZeroAmount();
        if (tokensIn > INITIAL_VIRTUAL_TOKENS - c.virtualTokens) revert InsufficientReserves();
        uint256 newVt = c.virtualTokens + tokensIn;
        newVu = Math.mulDiv(graduationTargetUsdc / 4, INITIAL_VIRTUAL_TOKENS, newVt, Math.Rounding.Ceil);
        if (newVu >= c.virtualUsdc) revert ZeroAmount();
        uint256 gross = c.virtualUsdc - newVu;
        if (gross > c.realUsdc) revert InsufficientReserves();
        fee = Math.mulDiv(gross, TRADE_FEE_BPS, 10000);
        usdcOut = gross - fee;
        if (usdcOut == 0) revert ZeroAmount();
    }

    function _virtualTokens(uint256 vu) private view returns (uint256) {
        return Math.mulDiv(graduationTargetUsdc / 4, INITIAL_VIRTUAL_TOKENS, vu, Math.Rounding.Ceil);
    }

    function _graduate(address token, Curve storage c) private {
        // c.graduated was set before the final buy's external calls.
        MemeToken(token).markGraduated();
        if (IArcPair(c.pair).totalSupply() != 0) revert InvalidPair();
        uint256 beforeUsdc = usdc.balanceOf(address(this));
        IArcPair(c.pair).skim(address(this));
        creatorFees[c.creator] += usdc.balanceOf(address(this)) - beforeUsdc;
        uint256 usdcLP = c.realUsdc;
        uint256 tokensLP = Math.mulDiv(usdcLP, c.virtualTokens, c.virtualUsdc);
        c.realUsdc = 0;
        uint256 heldTokens = IERC20(token).balanceOf(address(this));
        if (heldTokens < tokensLP) revert InsufficientReserves();
        MemeToken(token).burn(heldTokens - tokensLP);
        IERC20(token).safeTransfer(c.pair, tokensLP);
        usdc.safeTransfer(c.pair, usdcLP);
        IArcPair(c.pair).mint(address(0xdead));
        emit Graduated(token, c.pair, usdcLP, tokensLP);
    }

    function _known(address token) private view returns (Curve storage c) {
        c = _curves[token];
        if (c.creator == address(0)) revert UnknownToken();
    }

    function _active(address token) private view returns (Curve storage c) {
        c = _known(token);
        if (c.graduated) revert AlreadyGraduated();
    }

    function _nextTokenAddress() private view returns (address) {
        uint64 nonce = _tokenNonce;
        bytes memory encodedNonce;
        if (nonce < 128) {
            encodedNonce = abi.encodePacked(uint8(nonce));
        } else {
            uint256 length;
            uint64 n = nonce;
            while (n != 0) {
                ++length;
                n >>= 8;
            }
            encodedNonce = new bytes(length + 1);
            encodedNonce[0] = bytes1(uint8(0x80 + length));
            for (uint256 i; i < length; ++i) {
                encodedNonce[length - i] = bytes1(uint8(nonce >> (i * 8)));
            }
        }
        bytes memory payload = abi.encodePacked(bytes1(0x94), address(this), encodedNonce);
        return address(uint160(uint256(keccak256(abi.encodePacked(bytes1(uint8(0xc0 + payload.length)), payload)))));
    }
}
