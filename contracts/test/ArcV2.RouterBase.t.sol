// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2Base, MockDec} from "./ArcV2.Base.t.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcPair} from "../ArcPair.sol";
import {IArcRouterV2Pair} from "../ArcRouterV2.sol";

/// @dev Shared router fixture: tokens A,B,C (6 dec), D (18 dec); mixed constant-product / stable pools.
///      sAB: stable A/B (1bp)   cAB: cp A/B (30bps)   sBC: stable B/C (5bps)
///      cBC: cp B/C (30bps)     sCD: stable C/D (5bps)
abstract contract ArcV2RouterBase is ArcV2Base {
    ArcStablePair internal sAB;
    ArcPair internal cAB;
    ArcStablePair internal sBC;
    ArcPair internal cBC;
    ArcStablePair internal sCD;

    uint256 internal constant R6 = 1_000_000e6;
    uint256 internal constant R18 = 1_000_000e18;
    uint256 internal deadline;

    function setUp() public virtual override {
        super.setUp();
        deadline = block.timestamp + 1 hours;
        sAB = _mkStable(address(a6), address(b6), 1);
        cAB = _mkCp(address(a6), address(b6), 30);
        sBC = _mkStable(address(b6), address(c6), 5);
        cBC = _mkCp(address(b6), address(c6), 30);
        sCD = _mkStable(address(c6), address(d18), 5);
        _seed(address(sAB), address(a6), R6, address(b6), R6, lp);
        _seed(address(cAB), address(a6), R6, address(b6), R6, lp);
        _seed(address(sBC), address(b6), R6, address(c6), R6, lp);
        _seed(address(cBC), address(b6), R6, address(c6), R6, lp);
        _seed(address(sCD), address(c6), R6, address(d18), R18, lp);
    }

    function _swapAs(address who, address[] memory pairs, address[] memory path, uint256 amtIn, uint256 minOut, address to)
        internal
        returns (uint256)
    {
        vm.prank(who);
        return r.swapExactIn(pairs, path, amtIn, minOut, to, deadline);
    }

    function _bal(address token, address who) internal view returns (uint256) {
        return MockDec(token).balanceOf(who);
    }

    function _assertRouterEmpty() internal view {
        address ra = address(r);
        assertEq(_bal(address(a6), ra), 0, "router holds A");
        assertEq(_bal(address(b6), ra), 0, "router holds B");
        assertEq(_bal(address(c6), ra), 0, "router holds C");
        assertEq(_bal(address(d18), ra), 0, "router holds D");
        assertEq(sAB.balanceOf(ra) + cAB.balanceOf(ra) + sBC.balanceOf(ra) + cBC.balanceOf(ra) + sCD.balanceOf(ra), 0, "router holds LP");
        assertEq(ra.balance, 0);
    }

    function _assertSynced(address pair) internal view {
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        assertEq(_bal(p.token0(), pair), p.reserve0(), "reserve0 out of sync");
        assertEq(_bal(p.token1(), pair), p.reserve1(), "reserve1 out of sync");
    }

    function _assertAllSynced() internal view {
        _assertSynced(address(sAB));
        _assertSynced(address(cAB));
        _assertSynced(address(sBC));
        _assertSynced(address(cBC));
        _assertSynced(address(sCD));
    }

    // canonical routes
    function _r1Stable() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr1(address(sAB));
        path = _arr2(address(a6), address(b6));
    }

    function _r1Cp() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr1(address(cAB));
        path = _arr2(address(a6), address(b6));
    }

    /// A -sAB(stable)-> B -cBC(cp)-> C
    function _r2() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr2(address(sAB), address(cBC));
        path = _arr3(address(a6), address(b6), address(c6));
    }

    /// A -sAB(stable)-> B -cBC(cp)-> C -sCD(stable)-> D(18 dec)
    function _r3() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr3(address(sAB), address(cBC), address(sCD));
        path = _arr4(address(a6), address(b6), address(c6), address(d18));
    }

    /// D -sCD-> C -cBC-> B -sAB-> A (reverse)
    function _r3Rev() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr3(address(sCD), address(cBC), address(sAB));
        path = _arr4(address(d18), address(c6), address(b6), address(a6));
    }

    /// A -cAB(cp)-> B -sBC(stable)-> C
    function _r2CpStable() internal view returns (address[] memory pairs, address[] memory path) {
        pairs = _arr2(address(cAB), address(sBC));
        path = _arr3(address(a6), address(b6), address(c6));
    }
}
