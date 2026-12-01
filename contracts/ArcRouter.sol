// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcPair} from "./ArcPair.sol";
import {ArcFactory} from "./ArcFactory.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Noncustodial single-hop router. All token transfers go directly to pools or recipients.
contract ArcRouter is ReentrancyGuard {
    using SafeERC20 for IERC20;
    ArcFactory public immutable factory;

    error InvalidFactory();
    error InvalidPair();
    error InvalidToken();
    error InvalidRecipient();
    error Expired();
    error ZeroAmount();
    error InsufficientLiquidity();
    error Slippage();

    constructor(address factory_) {
        if (factory_ == address(0) || factory_.code.length == 0) revert InvalidFactory();
        factory = ArcFactory(factory_);
    }

    modifier beforeDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert Expired();
        _;
    }

    /// @notice Quote output for a single-hop swap at current reserves, including the pool fee.
    /// @dev Quotes have no deadline parameter and do not guarantee future execution prices.
    function getAmountOut(address pair, address tokenIn, uint256 amountIn) public view returns (uint256) {
        ArcPair pool = _pool(pair);
        if (amountIn == 0) revert ZeroAmount();
        uint256 reserveIn;
        uint256 reserveOut;
        if (tokenIn == pool.token0()) {
            reserveIn = pool.reserve0();
            reserveOut = pool.reserve1();
        } else if (tokenIn == pool.token1()) {
            reserveIn = pool.reserve1();
            reserveOut = pool.reserve0();
        } else revert InvalidToken();
        if (reserveIn == 0 || reserveOut == 0) revert InsufficientLiquidity();
        uint256 amountWithFee = amountIn * (10000 - pool.feeBps());
        return Math.mulDiv(amountWithFee, reserveOut, reserveIn * 10000 + amountWithFee);
    }

    /// @notice Transfer exact input directly to a registered pool and send output to `to` before the deadline.
    function swapExactIn(address pair, address tokenIn, uint256 amountIn, uint256 minAmountOut, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amountOut)
    {
        ArcPair pool = _pool(pair);
        _recipient(to, pool);
        amountOut = getAmountOut(pair, tokenIn, amountIn);
        if (amountOut == 0 || amountOut < minAmountOut) revert Slippage();
        IERC20(tokenIn).safeTransferFrom(msg.sender, pair, amountIn);
        bool zeroForOne = tokenIn == pool.token0();
        pool.swap(zeroForOne ? 0 : amountOut, zeroForOne ? amountOut : 0, to);
    }

    /// @notice Quote optimal token0/token1 contributions at current reserves, or both desired amounts for an empty pool.
    function quoteAddLiquidity(address pair, uint256 amount0Desired, uint256 amount1Desired)
        public view returns (uint256 amount0, uint256 amount1)
    {
        ArcPair pool = _pool(pair);
        if (amount0Desired == 0 || amount1Desired == 0) revert ZeroAmount();
        uint256 r0 = pool.reserve0();
        uint256 r1 = pool.reserve1();
        if (r0 == 0 && r1 == 0) return (amount0Desired, amount1Desired);
        if (r0 == 0 || r1 == 0) revert InsufficientLiquidity();
        uint256 amount1Optimal = Math.mulDiv(amount0Desired, r1, r0);
        if (amount1Optimal <= amount1Desired) return (amount0Desired, amount1Optimal);
        return (Math.mulDiv(amount1Desired, r0, r1), amount1Desired);
    }

    /// @notice Deposit optimal token0/token1 amounts directly to a registered pool and mint LP shares to `to`.
    function addLiquidity(address pair, uint256 amount0Desired, uint256 amount1Desired, uint256 amount0Min, uint256 amount1Min, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amount0, uint256 amount1, uint256 liquidity)
    {
        ArcPair pool = _pool(pair);
        _recipient(to, pool);
        (amount0, amount1) = quoteAddLiquidity(pair, amount0Desired, amount1Desired);
        if (amount0 == 0 || amount1 == 0 || amount0 < amount0Min || amount1 < amount1Min) revert Slippage();
        IERC20(pool.token0()).safeTransferFrom(msg.sender, pair, amount0);
        IERC20(pool.token1()).safeTransferFrom(msg.sender, pair, amount1);
        liquidity = pool.mint(to);
    }

    /// @notice Burn caller-approved LP shares and send underlying tokens directly to `to`, respecting minimums.
    function removeLiquidity(address pair, uint256 liquidity, uint256 amount0Min, uint256 amount1Min, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amount0, uint256 amount1)
    {
        ArcPair pool = _pool(pair);
        _recipient(to, pool);
        if (liquidity == 0) revert ZeroAmount();
        IERC20(pair).safeTransferFrom(msg.sender, pair, liquidity);
        (amount0, amount1) = pool.burn(to);
        if (amount0 < amount0Min || amount1 < amount1Min) revert Slippage();
    }

    function _pool(address pair) private view returns (ArcPair pool) {
        if (!factory.isPair(pair)) revert InvalidPair();
        pool = ArcPair(pair);
    }

    function _recipient(address to, ArcPair pool) private view {
        if (to == address(0) || to == address(this) || to == address(pool) || to == pool.token0() || to == pool.token1()) {
            revert InvalidRecipient();
        }
    }
}
