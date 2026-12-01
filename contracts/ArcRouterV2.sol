// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Minimal registry interface shared by both Arc factories.
interface IArcRouterV2Factory {
    function isPair(address pair) external view returns (bool);
}

/// @notice Minimal common pool interface; the stable quote is used only for stable-factory pools.
interface IArcRouterV2Pair {
    function token0() external view returns (address);
    function token1() external view returns (address);
    function reserve0() external view returns (uint112);
    function reserve1() external view returns (uint112);
    function feeBps() external view returns (uint256);
    function getAmountOut(uint256 amountIn, address tokenIn) external view returns (uint256);
    function mint(address to) external returns (uint256 liquidity);
    function burn(address to) external returns (uint256 amount0, uint256 amount1);
    function swap(uint256 amount0Out, uint256 amount1Out, address to) external;
}

/// @notice Noncustodial router for up to four distinct constant-product and/or stable pools.
/// @dev Standard, non-rebasing ERC-20s only. All transfers go directly to pools or recipients.
contract ArcRouterV2 is ReentrancyGuard {
    using SafeERC20 for IERC20;

    IArcRouterV2Factory public immutable cpFactory;
    IArcRouterV2Factory public immutable stableFactory;

    error InvalidFactory();
    error InvalidPair();
    error InvalidToken();
    error InvalidRecipient();
    error Expired();
    error ZeroAmount();
    error InsufficientLiquidity();
    error Slippage();
    error InvalidPath();
    error RepeatedPair();
    error RepeatedToken();
    error ReserveOverflow();

    constructor(address cpFactory_, address stableFactory_) {
        if (cpFactory_ == address(0) || stableFactory_ == address(0) || cpFactory_ == stableFactory_
            || cpFactory_.code.length == 0 || stableFactory_.code.length == 0) revert InvalidFactory();
        cpFactory = IArcRouterV2Factory(cpFactory_);
        stableFactory = IArcRouterV2Factory(stableFactory_);
    }

    modifier beforeDeadline(uint256 deadline) {
        if (block.timestamp > deadline) revert Expired();
        _;
    }

    /// @notice Quote output including the pool's immutable fee, at recorded reserves.
    /// @dev Like ArcRouter, views have no deadline parameter; execution always checks a deadline.
    function getAmountOut(address pair, address tokenIn, uint256 amountIn) public view returns (uint256) {
        IArcRouterV2Pair pool = _pool(pair);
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
        if (stableFactory.isPair(pair)) return pool.getAmountOut(amountIn, tokenIn);
        // Inputs exceeding this bound cannot be stored by ArcPair, and need not be quoted.
        if (amountIn > type(uint112).max - reserveIn) revert ReserveOverflow();
        uint256 amountWithFee = amountIn * (10000 - pool.feeBps());
        return Math.mulDiv(amountWithFee, reserveOut, reserveIn * 10000 + amountWithFee);
    }

    /// @notice Quote a route with one to four pools and no repeated pool or token.
    function getAmountsOut(address[] calldata pairs, address[] calldata path, uint256 amountIn)
        public view returns (uint256[] memory amounts)
    {
        _validateRoute(pairs, path);
        if (amountIn == 0) revert ZeroAmount();
        amounts = new uint256[](path.length);
        amounts[0] = amountIn;
        for (uint256 i; i < pairs.length; ++i) {
            amounts[i + 1] = getAmountOut(pairs[i], path[i], amounts[i]);
            if (amounts[i + 1] == 0) revert InsufficientLiquidity();
        }
    }

    /// @notice Pull input directly to the first pool and route each output directly to the next recipient.
    function swapExactIn(address[] calldata pairs, address[] calldata path, uint256 amountIn, uint256 minAmountOut, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amountOut)
    {
        uint256[] memory amounts = getAmountsOut(pairs, path, amountIn);
        _routeRecipient(to, path);
        if (amounts[amounts.length - 1] < minAmountOut) revert Slippage();
        IERC20 outputToken = IERC20(path[path.length - 1]);
        uint256 beforeBalance = outputToken.balanceOf(to);
        IERC20(path[0]).safeTransferFrom(msg.sender, pairs[0], amountIn);
        _swap(pairs, path, amounts, to);
        amountOut = outputToken.balanceOf(to) - beforeBalance;
        if (amountOut == 0 || amountOut < minAmountOut) revert Slippage();
    }

    /// @notice Quote reserve-ratio-optimal token0/token1 contributions for either pool type.
    function quoteAddLiquidity(address pair, uint256 amount0Desired, uint256 amount1Desired)
        public view returns (uint256 amount0, uint256 amount1)
    {
        IArcRouterV2Pair pool = _pool(pair);
        if (amount0Desired == 0 || amount1Desired == 0) revert ZeroAmount();
        uint256 r0 = pool.reserve0();
        uint256 r1 = pool.reserve1();
        if (r0 == 0 && r1 == 0) return (amount0Desired, amount1Desired);
        if (r0 == 0 || r1 == 0) revert InsufficientLiquidity();
        uint256 amount1Optimal = Math.mulDiv(amount0Desired, r1, r0);
        if (amount1Optimal <= amount1Desired) return (amount0Desired, amount1Optimal);
        return (Math.mulDiv(amount1Desired, r0, r1), amount1Desired);
    }

    /// @notice Send optimal deposits directly to a registered pool and mint shares to `to`.
    function addLiquidity(address pair, uint256 amount0Desired, uint256 amount1Desired, uint256 amount0Min, uint256 amount1Min, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amount0, uint256 amount1, uint256 liquidity)
    {
        IArcRouterV2Pair pool = _pool(pair);
        _recipient(to, pool);
        (amount0, amount1) = quoteAddLiquidity(pair, amount0Desired, amount1Desired);
        if (amount0 == 0 || amount1 == 0 || amount0 < amount0Min || amount1 < amount1Min) revert Slippage();
        IERC20(pool.token0()).safeTransferFrom(msg.sender, pair, amount0);
        IERC20(pool.token1()).safeTransferFrom(msg.sender, pair, amount1);
        liquidity = pool.mint(to);
    }

    /// @notice Burn caller-approved shares and send underlying tokens directly to `to`.
    function removeLiquidity(address pair, uint256 liquidity, uint256 amount0Min, uint256 amount1Min, address to, uint256 deadline)
        external nonReentrant beforeDeadline(deadline) returns (uint256 amount0, uint256 amount1)
    {
        IArcRouterV2Pair pool = _pool(pair);
        _recipient(to, pool);
        if (liquidity == 0) revert ZeroAmount();
        IERC20(pair).safeTransferFrom(msg.sender, pair, liquidity);
        (amount0, amount1) = pool.burn(to);
        if (amount0 < amount0Min || amount1 < amount1Min) revert Slippage();
    }

    function _swap(address[] calldata pairs, address[] calldata path, uint256[] memory amounts, address to) private {
        for (uint256 i; i < pairs.length; ++i) {
            IArcRouterV2Pair pool = IArcRouterV2Pair(pairs[i]);
            bool zeroForOne = path[i] == pool.token0();
            uint256 output = amounts[i + 1];
            address recipient = i + 1 < pairs.length ? pairs[i + 1] : to;
            pool.swap(zeroForOne ? 0 : output, zeroForOne ? output : 0, recipient);
        }
    }

    function _validateRoute(address[] calldata pairs, address[] calldata path) private view {
        if (pairs.length == 0 || pairs.length > 4 || path.length != pairs.length + 1) revert InvalidPath();
        for (uint256 i; i < pairs.length; ++i) {
            IArcRouterV2Pair pool = _pool(pairs[i]);
            address t0 = pool.token0();
            address t1 = pool.token1();
            if (!((path[i] == t0 && path[i + 1] == t1) || (path[i] == t1 && path[i + 1] == t0))) {
                revert InvalidToken();
            }
            for (uint256 j; j < i; ++j) {
                if (pairs[j] == pairs[i]) revert RepeatedPair();
            }
        }
        for (uint256 i; i < path.length; ++i) {
            for (uint256 j; j < i; ++j) {
                if (path[j] == path[i]) revert RepeatedToken();
            }
        }
    }

    function _pool(address pair) private view returns (IArcRouterV2Pair pool) {
        if (!_isPair(pair)) revert InvalidPair();
        pool = IArcRouterV2Pair(pair);
    }

    function _isPair(address pair) private view returns (bool) {
        return cpFactory.isPair(pair) || stableFactory.isPair(pair);
    }

    function _routeRecipient(address to, address[] calldata path) private view {
        if (to == address(0) || to == address(this) || _isPair(to)) revert InvalidRecipient();
        for (uint256 i; i < path.length; ++i) {
            if (to == path[i]) revert InvalidRecipient();
        }
    }

    function _recipient(address to, IArcRouterV2Pair pool) private view {
        if (to == address(0) || to == address(this) || _isPair(to) || to == pool.token0() || to == pool.token1()) {
            revert InvalidRecipient();
        }
    }
}
