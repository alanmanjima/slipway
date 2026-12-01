// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Permissionless constant-product pool with permanently fixed swap fee.
contract ArcPair is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant MINIMUM_LIQUIDITY = 1000;
    address public immutable factory;
    address public immutable token0;
    address public immutable token1;
    uint256 public immutable feeBps;
    uint112 public reserve0;
    uint112 public reserve1;

    error InvalidTokens();
    error InvalidFee();
    error InvalidRecipient();
    error InsufficientLiquidity();
    error InsufficientInput();
    error InvariantViolation();
    error ReserveOverflow();
    error UninitializedPair();

    event Mint(address indexed sender, uint256 amount0, uint256 amount1);
    event Burn(address indexed sender, uint256 amount0, uint256 amount1, address indexed to);
    event Swap(address indexed sender, uint256 amount0In, uint256 amount1In, uint256 amount0Out, uint256 amount1Out, address indexed to);
    event Sync(uint112 reserve0, uint112 reserve1);

    constructor(address token0_, address token1_, uint256 feeBps_) ERC20("Arc LP", "ARC-LP") {
        if (token0_ == address(0) || token0_ >= token1_) revert InvalidTokens();
        if (feeBps_ != 5 && feeBps_ != 30 && feeBps_ != 100) revert InvalidFee();
        factory = msg.sender;
        token0 = token0_;
        token1 = token1_;
        feeBps = feeBps_;
    }

    /// @notice Mint LP shares for tokens already transferred to this pool.
    function mint(address to) external nonReentrant returns (uint256 liquidity) {
        _checkRecipient(to);
        (uint256 balance0, uint256 balance1) = _balances();
        uint256 amount0 = balance0 - reserve0;
        uint256 amount1 = balance1 - reserve1;
        uint256 supply = totalSupply();
        if (supply == 0) {
            uint256 root = Math.sqrt(amount0 * amount1);
            if (root <= MINIMUM_LIQUIDITY) revert InsufficientLiquidity();
            liquidity = root - MINIMUM_LIQUIDITY;
            _mint(address(0xdead), MINIMUM_LIQUIDITY);
        } else {
            liquidity = Math.min(Math.mulDiv(amount0, supply, reserve0), Math.mulDiv(amount1, supply, reserve1));
            if (liquidity == 0) revert InsufficientLiquidity();
        }
        _mint(to, liquidity);
        _update(balance0, balance1);
        emit Mint(msg.sender, amount0, amount1);
    }

    /// @notice Burn all LP shares previously transferred to this pool and send underlying tokens to `to`.
    function burn(address to) external nonReentrant returns (uint256 amount0, uint256 amount1) {
        _checkRecipient(to);
        (uint256 balance0, uint256 balance1) = _balances();
        uint256 liquidity = balanceOf(address(this));
        uint256 supply = totalSupply();
        if (supply == 0 || liquidity == 0) revert InsufficientLiquidity();
        amount0 = Math.mulDiv(liquidity, balance0, supply);
        amount1 = Math.mulDiv(liquidity, balance1, supply);
        if (amount0 == 0 || amount1 == 0) revert InsufficientLiquidity();
        _burn(address(this), liquidity);
        IERC20(token0).safeTransfer(to, amount0);
        IERC20(token1).safeTransfer(to, amount1);
        (balance0, balance1) = _balances();
        _update(balance0, balance1);
        emit Burn(msg.sender, amount0, amount1, to);
    }

    /// @notice Exchange prepaid input for output; no callback or flash-swap execution is supported.
    function swap(uint256 amount0Out, uint256 amount1Out, address to) external nonReentrant {
        _checkRecipient(to);
        uint256 r0 = reserve0;
        uint256 r1 = reserve1;
        if (amount0Out == 0 && amount1Out == 0) revert InsufficientInput();
        if (amount0Out >= r0 || amount1Out >= r1) revert InsufficientLiquidity();
        if (amount0Out != 0) IERC20(token0).safeTransfer(to, amount0Out);
        if (amount1Out != 0) IERC20(token1).safeTransfer(to, amount1Out);
        (uint256 balance0, uint256 balance1) = _balances();
        uint256 amount0In = balance0 > r0 - amount0Out ? balance0 - (r0 - amount0Out) : 0;
        uint256 amount1In = balance1 > r1 - amount1Out ? balance1 - (r1 - amount1Out) : 0;
        if (amount0In == 0 && amount1In == 0) revert InsufficientInput();
        uint256 adjusted0 = balance0 * 10000 - amount0In * feeBps;
        uint256 adjusted1 = balance1 * 10000 - amount1In * feeBps;
        if (adjusted0 * adjusted1 < r0 * r1 * 10000 ** 2) revert InvariantViolation();
        _update(balance0, balance1);
        emit Swap(msg.sender, amount0In, amount1In, amount0Out, amount1Out, to);
    }

    /// @notice Send unaccounted token balances to `to`, leaving reserves unchanged.
    function skim(address to) external nonReentrant {
        _checkRecipient(to);
        uint256 excess0 = IERC20(token0).balanceOf(address(this)) - reserve0;
        uint256 excess1 = IERC20(token1).balanceOf(address(this)) - reserve1;
        if (excess0 != 0) IERC20(token0).safeTransfer(to, excess0);
        if (excess1 != 0) IERC20(token1).safeTransfer(to, excess1);
    }

    /// @notice Synchronize an initialized pool; pre-mint donations must remain skimmable.
    /// @dev Disallowing sync before the first mint prevents one-sided donation griefing of launchpad graduation.
    function sync() external nonReentrant {
        if (totalSupply() == 0) revert UninitializedPair();
        (uint256 balance0, uint256 balance1) = _balances();
        _update(balance0, balance1);
    }

    function _checkRecipient(address to) private view {
        if (to == address(0) || to == address(this) || to == token0 || to == token1) revert InvalidRecipient();
    }

    function _balances() private view returns (uint256 balance0, uint256 balance1) {
        balance0 = IERC20(token0).balanceOf(address(this));
        balance1 = IERC20(token1).balanceOf(address(this));
        if (balance0 > type(uint112).max || balance1 > type(uint112).max) revert ReserveOverflow();
    }

    function _update(uint256 balance0, uint256 balance1) private {
        reserve0 = uint112(balance0);
        reserve1 = uint112(balance1);
        emit Sync(reserve0, reserve1);
    }
}
