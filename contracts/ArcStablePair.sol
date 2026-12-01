// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @notice Permissionless stable-swap pool with an immutable input fee and no callbacks.
/// @dev Standard, non-rebasing ERC-20s only. Fees remain in the pool for LPs.
contract ArcStablePair is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    uint256 public constant MINIMUM_LIQUIDITY = 1000;
    // At this bound k <= 2e74, f <= 2e74 and d <= 4e42, all below uint256.max.
    // The bound applies to each normalized balance, not only to their product.
    uint256 private constant MAX_NORMALIZED_RESERVE = 1e32;
    uint256 private constant ONE = 1e18;
    address public immutable factory;
    address public immutable token0;
    address public immutable token1;
    uint256 public immutable feeBps;
    uint256 public immutable decimals0;
    uint256 public immutable decimals1;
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
    error InvalidDecimals();
    error InvalidToken();
    error NonConvergence();

    event Mint(address indexed sender, uint256 amount0, uint256 amount1);
    event Burn(address indexed sender, uint256 amount0, uint256 amount1, address indexed to);
    event Swap(address indexed sender, uint256 amount0In, uint256 amount1In, uint256 amount0Out, uint256 amount1Out, address indexed to);
    event Sync(uint112 reserve0, uint112 reserve1);

    constructor(address token0_, address token1_, uint256 feeBps_) ERC20("Arc Stable LP", "ARCS-LP") {
        if (token0_ == address(0) || token0_ >= token1_) revert InvalidTokens();
        if (feeBps_ != 1 && feeBps_ != 5) revert InvalidFee();
        uint8 d0 = IERC20Metadata(token0_).decimals();
        uint8 d1 = IERC20Metadata(token1_).decimals();
        if (d0 > 18 || d1 > 18) revert InvalidDecimals();
        factory = msg.sender;
        token0 = token0_;
        token1 = token1_;
        feeBps = feeBps_;
        decimals0 = 10 ** uint256(d0);
        decimals1 = 10 ** uint256(d1);
    }

    function isStable() external pure returns (bool) {
        return true;
    }

    /// @notice Mint LP shares for tokens already transferred to this pool.
    function mint(address to) external nonReentrant returns (uint256 liquidity) {
        _checkRecipient(to);
        (uint256 balance0, uint256 balance1) = _balances();
        uint256 amount0 = balance0 - reserve0;
        uint256 amount1 = balance1 - reserve1;
        uint256 supply = totalSupply();
        if (supply == 0) {
            // Both raw balances are bounded to uint112 before this multiplication.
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

    /// @notice Burn all LP shares previously transferred to this pool.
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

    /// @notice Exchange prepaid input for output without any callback.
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
        _validateSwapInvariant(balance0, balance1, amount0In, amount1In, r0, r1);
        _update(balance0, balance1);
        emit Swap(msg.sender, amount0In, amount1In, amount0Out, amount1Out, to);
    }

    /// @notice Quote a conservatively rounded output at the recorded reserves.
    function getAmountOut(uint256 amountIn, address tokenIn) external view returns (uint256) {
        if (tokenIn != token0 && tokenIn != token1) revert InvalidToken();
        if (amountIn == 0) revert InsufficientInput();
        if (tokenIn == token0) return _quote(amountIn, reserve0, reserve1, decimals0, decimals1);
        return _quote(amountIn, reserve1, reserve0, decimals1, decimals0);
    }

    function _quote(uint256 amountIn, uint256 rIn, uint256 rOut, uint256 scaleIn, uint256 scaleOut) private view returns (uint256) {
        if (rIn == 0 || rOut == 0) revert InsufficientLiquidity();
        if (amountIn > type(uint112).max - rIn) revert ReserveOverflow();
        _checkBalance(rIn + amountIn, scaleIn);
        // Round net input down, rather than rounding the fee down (which could overquote).
        uint256 x = Math.mulDiv(rIn + Math.mulDiv(amountIn, 10000 - feeBps, 10000), ONE, scaleIn);
        uint256 oldY = Math.mulDiv(rOut, ONE, scaleOut);
        uint256 y = _getY(x, _k(reserve0, reserve1), oldY);
        if (y >= oldY) return 0;
        uint256 output = Math.mulDiv(oldY - y, scaleOut, ONE);
        if (output <= 1) return 0;
        return _tighten(x, rOut, scaleOut, output - 1);
    }

    /// @dev Solidly's expanded f and the factored k differ by integer rounding. Verify against
    /// the exact swap invariant; if needed, reduce the quote, never increase it.
    function _tighten(uint256 x, uint256 rOut, uint256 scaleOut, uint256 output) private view returns (uint256) {
        uint256 target = _k(reserve0, reserve1);
        if (_kNormalized(x, Math.mulDiv(rOut - output, ONE, scaleOut)) >= target) return output;
        uint256 low;
        uint256 high = output;
        // output < a uint112 reserve, so this terminates within 112 iterations.
        while (low < high) {
            uint256 mid = low + (high - low + 1) / 2;
            if (_kNormalized(x, Math.mulDiv(rOut - mid, ONE, scaleOut)) >= target) low = mid;
            else high = mid - 1;
        }
        return low;
    }

    /// @notice Recover excess balances without changing reserves, including before first mint.
    function skim(address to) external nonReentrant {
        _checkRecipient(to);
        uint256 excess0 = IERC20(token0).balanceOf(address(this)) - reserve0;
        uint256 excess1 = IERC20(token1).balanceOf(address(this)) - reserve1;
        if (excess0 != 0) IERC20(token0).safeTransfer(to, excess0);
        if (excess1 != 0) IERC20(token1).safeTransfer(to, excess1);
    }

    /// @notice Synchronize an initialized pool; pre-mint donations remain skimmable.
    function sync() external nonReentrant {
        if (totalSupply() == 0) revert UninitializedPair();
        (uint256 balance0, uint256 balance1) = _balances();
        _update(balance0, balance1);
    }

    function _validateSwapInvariant(
        uint256 balance0,
        uint256 balance1,
        uint256 amount0In,
        uint256 amount1In,
        uint256 r0,
        uint256 r1
    ) private view {
        uint256 adjusted0 = balance0 * 10000 - amount0In * feeBps;
        uint256 adjusted1 = balance1 * 10000 - amount1In * feeBps;
        // Normalize before dropping the fee denominator, preserving fractional raw-token fees.
        uint256 x = Math.mulDiv(adjusted0, ONE, decimals0 * 10000);
        uint256 y = Math.mulDiv(adjusted1, ONE, decimals1 * 10000);
        if (_kNormalized(x, y) < _k(r0, r1)) revert InvariantViolation();
    }

    function _k(uint256 x, uint256 y) private view returns (uint256) {
        return _kNormalized(Math.mulDiv(x, ONE, decimals0), Math.mulDiv(y, ONE, decimals1));
    }

    function _kNormalized(uint256 x, uint256 y) private pure returns (uint256) {
        uint256 xy = Math.mulDiv(x, y, ONE);
        uint256 sum = Math.mulDiv(x, x, ONE) + Math.mulDiv(y, y, ONE);
        return Math.mulDiv(xy, sum, ONE);
    }

    /// @dev Solidly's expanded x*y^3 + x^3*y, in 18-decimal fixed point.
    function _f(uint256 x, uint256 y) private pure returns (uint256) {
        uint256 y3 = Math.mulDiv(Math.mulDiv(y, y, ONE), y, ONE);
        uint256 x3 = Math.mulDiv(Math.mulDiv(x, x, ONE), x, ONE);
        return Math.mulDiv(x, y3, ONE) + Math.mulDiv(x3, y, ONE);
    }

    function _d(uint256 x, uint256 y) private pure returns (uint256) {
        return 3 * Math.mulDiv(x, Math.mulDiv(y, y, ONE), ONE)
            + Math.mulDiv(Math.mulDiv(x, x, ONE), x, ONE);
    }

    /// @dev Bounded Solidly Newton iteration. Return the higher endpoint at unit convergence.
    function _getY(uint256 x, uint256 target, uint256 y) private pure returns (uint256) {
        for (uint256 i; i < 255; ++i) {
            uint256 previous = y;
            uint256 value = _f(x, y);
            if (value == target) return y;
            uint256 derivative = _d(x, y);
            if (derivative == 0) revert NonConvergence();
            uint256 dy = Math.mulDiv(value > target ? value - target : target - value, ONE, derivative);
            if (value < target) {
                if (dy > MAX_NORMALIZED_RESERVE - y) revert NonConvergence();
                y += dy;
            } else {
                if (dy > y) revert NonConvergence();
                y -= dy;
            }
            if (dy <= 1) return Math.max(previous, y);
        }
        revert NonConvergence();
    }

    function _checkRecipient(address to) private view {
        if (to == address(0) || to == address(this) || to == token0 || to == token1) revert InvalidRecipient();
    }

    function _checkBalance(uint256 balance, uint256 scale) private pure {
        if (balance > type(uint112).max || Math.mulDiv(balance, ONE, scale) > MAX_NORMALIZED_RESERVE) {
            revert ReserveOverflow();
        }
    }

    function _balances() private view returns (uint256 balance0, uint256 balance1) {
        balance0 = IERC20(token0).balanceOf(address(this));
        balance1 = IERC20(token1).balanceOf(address(this));
        _checkBalance(balance0, decimals0);
        _checkBalance(balance1, decimals1);
    }

    function _update(uint256 balance0, uint256 balance1) private {
        reserve0 = uint112(balance0);
        reserve1 = uint112(balance1);
        emit Sync(reserve0, reserve1);
    }
}
