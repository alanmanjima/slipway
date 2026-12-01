// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ArcPair} from "../ArcPair.sol";
import {ArcFactory} from "../ArcFactory.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcStableFactory} from "../ArcStableFactory.sol";
import {ArcRouterV2, IArcRouterV2Pair} from "../ArcRouterV2.sol";

/// @dev Mock ERC-20 with configurable decimals (name clash-free with Arc.Base's MockERC20).
contract MockDec is ERC20 {
    uint8 private immutable _dec;

    constructor(string memory n, string memory s, uint8 d) ERC20(n, s) {
        _dec = d;
    }

    function decimals() public view override returns (uint8) {
        return _dec;
    }

    function mint(address to, uint256 amt) external {
        _mint(to, amt);
    }
}

abstract contract ArcV2Base is Test {
    ArcFactory internal cpF;
    ArcStableFactory internal sF;
    ArcRouterV2 internal r;

    MockDec internal a6; // 6 decimals
    MockDec internal b6; // 6 decimals
    MockDec internal c6; // 6 decimals
    MockDec internal d18; // 18 decimals

    address internal lp = makeAddr("lp");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");

    uint256 internal constant ONE = 1e18;
    uint256 internal constant HUGE6 = 1e27;
    uint256 internal constant HUGE18 = 1e45;

    function setUp() public virtual {
        cpF = new ArcFactory();
        sF = new ArcStableFactory();
        r = new ArcRouterV2(address(cpF), address(sF));
        a6 = new MockDec("A", "A", 6);
        b6 = new MockDec("B", "B", 6);
        c6 = new MockDec("C", "C", 6);
        d18 = new MockDec("D", "D", 18);
        address[3] memory users = [lp, alice, bob];
        for (uint256 i; i < users.length; ++i) {
            a6.mint(users[i], HUGE6);
            b6.mint(users[i], HUGE6);
            c6.mint(users[i], HUGE6);
            d18.mint(users[i], HUGE18);
            vm.startPrank(users[i]);
            a6.approve(address(r), type(uint256).max);
            b6.approve(address(r), type(uint256).max);
            c6.approve(address(r), type(uint256).max);
            d18.approve(address(r), type(uint256).max);
            vm.stopPrank();
        }
    }

    // ------------------------------------------------------------ helpers

    function _mkStable(address x, address y, uint256 fee) internal returns (ArcStablePair) {
        return ArcStablePair(sF.createPair(x, y, fee));
    }

    function _mkCp(address x, address y, uint256 fee) internal returns (ArcPair) {
        return ArcPair(cpF.createPair(x, y, fee));
    }

    /// @dev Order-agnostic seed: transfer-by-mint ax of tx and ay of ty to the pair, then mint LP to `to`.
    function _seed(address pair, address tx_, uint256 ax, address ty, uint256 ay, address to)
        internal
        returns (uint256 liq)
    {
        MockDec(tx_).mint(pair, ax);
        MockDec(ty).mint(pair, ay);
        liq = IArcRouterV2Pair(pair).mint(to);
    }

    /// @dev Pay `amtIn` of `tokenIn` straight into the pair, swap the quoted amount out to `to`.
    function _swapIn(address pair, address tokenIn, uint256 amtIn, address to) internal returns (uint256 out) {
        out = r.getAmountOut(pair, tokenIn, amtIn);
        _rawSwap(pair, tokenIn, amtIn, out, to);
    }

    /// @dev Pay `amtIn` and request an explicit `out` (no quote).
    function _rawSwap(address pair, address tokenIn, uint256 amtIn, uint256 out, address to) internal {
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        MockDec(tokenIn).mint(pair, amtIn);
        bool zeroForOne = tokenIn == p.token0();
        p.swap(zeroForOne ? 0 : out, zeroForOne ? out : 0, to);
    }

    /// @dev Replica of the pair's rounded-down stable invariant on recorded reserves.
    function _kRep(ArcStablePair p) internal view returns (uint256) {
        uint256 x = Math.mulDiv(p.reserve0(), ONE, p.decimals0());
        uint256 y = Math.mulDiv(p.reserve1(), ONE, p.decimals1());
        uint256 xy = Math.mulDiv(x, y, ONE);
        uint256 sum = Math.mulDiv(x, x, ONE) + Math.mulDiv(y, y, ONE);
        return Math.mulDiv(xy, sum, ONE);
    }

    function _isAllowed(bytes memory err, bytes4[] memory allowed) internal pure returns (bool) {
        if (err.length < 4) return false;
        bytes4 sel;
        assembly {
            sel := mload(add(err, 32))
        }
        for (uint256 i; i < allowed.length; ++i) {
            if (allowed[i] == sel) return true;
        }
        return false;
    }

    function _arr1(address x) internal pure returns (address[] memory a) {
        a = new address[](1);
        a[0] = x;
    }

    function _arr2(address x, address y) internal pure returns (address[] memory a) {
        a = new address[](2);
        a[0] = x;
        a[1] = y;
    }

    function _arr3(address x, address y, address z) internal pure returns (address[] memory a) {
        a = new address[](3);
        a[0] = x;
        a[1] = y;
        a[2] = z;
    }

    function _arr4(address x, address y, address z, address w) internal pure returns (address[] memory a) {
        a = new address[](4);
        a[0] = x;
        a[1] = y;
        a[2] = z;
        a[3] = w;
    }
}
