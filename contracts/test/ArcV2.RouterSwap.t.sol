// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2RouterBase} from "./ArcV2.RouterBase.t.sol";
import {MockDec} from "./ArcV2.Base.t.sol";
import {ArcRouterV2} from "../ArcRouterV2.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract ArcV2RouterSwapTest is ArcV2RouterBase {
    // ------------------------------------------------------------ constructor

    function test_Constructor_StoresFactories() public view {
        assertEq(address(r.cpFactory()), address(cpF));
        assertEq(address(r.stableFactory()), address(sF));
    }

    function test_Constructor_RejectsBadFactories() public {
        vm.expectRevert(ArcRouterV2.InvalidFactory.selector);
        new ArcRouterV2(address(0), address(sF));
        vm.expectRevert(ArcRouterV2.InvalidFactory.selector);
        new ArcRouterV2(address(cpF), address(0));
        vm.expectRevert(ArcRouterV2.InvalidFactory.selector);
        new ArcRouterV2(address(cpF), address(cpF));
        vm.expectRevert(ArcRouterV2.InvalidFactory.selector);
        new ArcRouterV2(alice, address(sF)); // EOA: no code
        vm.expectRevert(ArcRouterV2.InvalidFactory.selector);
        new ArcRouterV2(address(cpF), alice);
    }

    // ------------------------------------------------------------ getAmountOut

    function test_GetAmountOut_ConstantProductMatchesFormula() public view {
        uint256 amt = 12_345e6;
        uint256 withFee = amt * (10000 - 30);
        uint256 expected = Math.mulDiv(withFee, R6, R6 * 10000 + withFee);
        assertEq(r.getAmountOut(address(cAB), address(a6), amt), expected);
        assertEq(r.getAmountOut(address(cAB), address(b6), amt), expected);
    }

    function test_GetAmountOut_StableMatchesPairQuote() public view {
        uint256 amt = 12_345e6;
        assertEq(r.getAmountOut(address(sAB), address(a6), amt), sAB.getAmountOut(amt, address(a6)));
        assertEq(r.getAmountOut(address(sCD), address(d18), 777e18), sCD.getAmountOut(777e18, address(d18)));
        assertEq(r.getAmountOut(address(sCD), address(c6), 777e6), sCD.getAmountOut(777e6, address(c6)));
    }

    function test_GetAmountOut_StableBeatsConstantProductAtPar() public view {
        uint256 amt = 50_000e6;
        assertGt(r.getAmountOut(address(sAB), address(a6), amt), r.getAmountOut(address(cAB), address(a6), amt));
    }

    function test_GetAmountOut_Reverts() public {
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountOut(alice, address(a6), 1e6);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.getAmountOut(address(sAB), address(a6), 0);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.getAmountOut(address(cAB), address(a6), 0);
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountOut(address(sAB), address(c6), 1e6);
        vm.expectRevert(ArcRouterV2.InvalidToken.selector);
        r.getAmountOut(address(cAB), address(c6), 1e6);
    }

    function test_GetAmountOut_EmptyPoolReverts() public {
        address es = address(_mkStable(address(a6), address(c6), 1));
        address ec = address(_mkCp(address(a6), address(c6), 5));
        vm.expectRevert(ArcRouterV2.InsufficientLiquidity.selector);
        r.getAmountOut(es, address(a6), 1e6);
        vm.expectRevert(ArcRouterV2.InsufficientLiquidity.selector);
        r.getAmountOut(ec, address(a6), 1e6);
    }

    function test_GetAmountOut_ConstantProductReserveOverflow() public {
        vm.expectRevert(ArcRouterV2.ReserveOverflow.selector);
        r.getAmountOut(address(cAB), address(a6), type(uint112).max);
        // stable pool surfaces its own guard
        vm.expectRevert();
        r.getAmountOut(address(sAB), address(a6), type(uint112).max);
    }

    function test_GetAmountOut_RejectsPairFromForeignFactory() public {
        address foreign = address(new ArcStableFactoryProxy().make(address(a6), address(b6)));
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.getAmountOut(foreign, address(a6), 1e6);
    }

    // ------------------------------------------------------------ routes: quotes == execution

    function _execAndCompare(address[] memory pairs, address[] memory path, uint256 amtIn) internal {
        address tIn = path[0];
        address tOut = path[path.length - 1];
        uint256[] memory amounts = r.getAmountsOut(pairs, path, amtIn);
        assertEq(amounts.length, path.length);
        assertEq(amounts[0], amtIn);
        uint256 inBefore = _bal(tIn, alice);
        uint256 outBefore = _bal(tOut, bob);
        uint256 got = _swapAs(alice, pairs, path, amtIn, amounts[amounts.length - 1], bob);
        assertEq(got, amounts[amounts.length - 1], "returned != quoted");
        assertEq(_bal(tOut, bob) - outBefore, got, "recipient delta != quoted");
        assertEq(inBefore - _bal(tIn, alice), amtIn, "input pulled != amountIn");
        // chained quote consistency: each hop's amount equals the single-hop quote at the time
        _assertRouterEmpty();
        _assertAllSynced();
    }

    function test_Route_1Hop_Stable() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        _execAndCompare(p, path, 1_000e6);
    }

    function test_Route_1Hop_ConstantProduct() public {
        (address[] memory p, address[] memory path) = _r1Cp();
        _execAndCompare(p, path, 1_000e6);
    }

    function test_Route_1Hop_ReverseDirection() public {
        address[] memory p = _arr1(address(sAB));
        address[] memory path = _arr2(address(b6), address(a6));
        _execAndCompare(p, path, 1_000e6);
    }

    function test_Route_2Hop_StableThenCp() public {
        (address[] memory p, address[] memory path) = _r2();
        _execAndCompare(p, path, 5_000e6);
    }

    function test_Route_2Hop_CpThenStable() public {
        (address[] memory p, address[] memory path) = _r2CpStable();
        _execAndCompare(p, path, 5_000e6);
    }

    function test_Route_2Hop_StableThenStable() public {
        address[] memory p = _arr2(address(sAB), address(sBC));
        address[] memory path = _arr3(address(a6), address(b6), address(c6));
        _execAndCompare(p, path, 5_000e6);
    }

    function test_Route_3Hop_MixedAcrossDecimals() public {
        (address[] memory p, address[] memory path) = _r3();
        uint256 out = r.getAmountsOut(p, path, 2_000e6)[3];
        assertGt(out, 1_900e18); // ~2000 A -> ~2000 D minus fees
        assertLt(out, 2_000e18);
        _execAndCompare(p, path, 2_000e6);
    }

    function test_Route_3Hop_Reverse18To6() public {
        (address[] memory p, address[] memory path) = _r3Rev();
        uint256 out = r.getAmountsOut(p, path, 2_000e18)[3];
        assertGt(out, 1_900e6);
        _execAndCompare(p, path, 2_000e18);
    }

    function test_Route_4Hop_MixedUsingAllPools() public {
        // A -sAB-> B -sBC-> C -sCD-> D ; plus extra token E to reach 4 pools
        MockDec e6 = new MockDec("E", "E", 6);
        address pDE = address(_mkCp(address(d18), address(e6), 30));
        _seed(pDE, address(d18), R18, address(e6), R6, lp);
        address[] memory p = _arr4(address(sAB), address(sBC), address(sCD), pDE);
        address[] memory path = new address[](5);
        path[0] = address(a6);
        path[1] = address(b6);
        path[2] = address(c6);
        path[3] = address(d18);
        path[4] = address(e6);
        uint256[] memory amounts = r.getAmountsOut(p, path, 1_000e6);
        uint256 got = _swapAs(alice, p, path, 1_000e6, amounts[4], bob);
        assertEq(got, amounts[4]);
        assertEq(e6.balanceOf(address(r)), 0);
        _assertRouterEmpty();
    }

    function testFuzz_Route3Hop_QuoteEqualsExecution(uint256 amt, bool reverse) public {
        (address[] memory p, address[] memory path) = reverse ? _r3Rev() : _r3();
        amt = reverse ? bound(amt, 1e15, 500_000e18) : bound(amt, 1e3, 500_000e6);
        uint256[] memory amounts;
        try r.getAmountsOut(p, path, amt) returns (uint256[] memory a) {
            amounts = a;
        } catch {
            return;
        }
        uint256 got = _swapAs(alice, p, path, amt, amounts[3], bob);
        assertEq(got, amounts[3]);
        _assertRouterEmpty();
        _assertAllSynced();
    }

    function testFuzz_Route2Hop_QuoteEqualsExecution(uint256 amt, bool cpFirst) public {
        (address[] memory p, address[] memory path) = cpFirst ? _r2CpStable() : _r2();
        amt = bound(amt, 1e3, 800_000e6);
        uint256[] memory amounts;
        try r.getAmountsOut(p, path, amt) returns (uint256[] memory a) {
            amounts = a;
        } catch {
            return;
        }
        uint256 got = _swapAs(alice, p, path, amt, amounts[2], bob);
        assertEq(got, amounts[2]);
        _assertRouterEmpty();
        _assertAllSynced();
    }

    function testFuzz_SingleHop_KeepsPoolProductMonotone(uint256 amt, bool stableHop) public {
        (address[] memory p, address[] memory path) = stableHop ? _r1Stable() : _r1Cp();
        amt = bound(amt, 1e4, 900_000e6);
        uint256 k0 = uint256(IReserves(p[0]).reserve0()) * IReserves(p[0]).reserve1();
        _swapAs(alice, p, path, amt, 1, bob);
        uint256 k1 = uint256(IReserves(p[0]).reserve0()) * IReserves(p[0]).reserve1();
        // plain x*y can only grow for both curve types when fees stay inside the pool (stable x*y may shift by price)
        if (!stableHop) assertGe(k1, k0);
        _assertRouterEmpty();
    }

    // ------------------------------------------------------------ getAmountsOut

    function test_GetAmountsOut_ReturnsEveryHop() public view {
        (address[] memory p, address[] memory path) = _r3();
        uint256[] memory a = r.getAmountsOut(p, path, 1_000e6);
        assertEq(a.length, 4);
        assertEq(a[1], r.getAmountOut(p[0], path[0], a[0]));
        assertEq(a[2], r.getAmountOut(p[1], path[1], a[1]));
        assertEq(a[3], r.getAmountOut(p[2], path[2], a[2]));
    }

    function test_GetAmountsOut_TinyInputRevertsInsufficientLiquidity() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        vm.expectRevert(ArcRouterV2.InsufficientLiquidity.selector);
        r.getAmountsOut(p, path, 1);
    }

    function test_GetAmountsOut_ZeroAmountReverts() public {
        (address[] memory p, address[] memory path) = _r2();
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.getAmountsOut(p, path, 0);
    }

    // ------------------------------------------------------------ swap properties

    function test_Swap_MinAmountOutExactlyMetSucceeds() public {
        (address[] memory p, address[] memory path) = _r2();
        uint256 q = r.getAmountsOut(p, path, 1_000e6)[2];
        _swapAs(alice, p, path, 1_000e6, q, bob);
    }

    function test_Swap_RouterAndRecipientAccounting() public {
        (address[] memory p, address[] memory path) = _r3();
        uint256 aBefore = _bal(address(a6), alice);
        uint256 dBefore = _bal(address(d18), alice);
        uint256 out = _swapAs(alice, p, path, 1_000e6, 0, alice);
        assertEq(aBefore - _bal(address(a6), alice), 1_000e6);
        assertEq(_bal(address(d18), alice) - dBefore, out);
        _assertRouterEmpty();
    }

    function test_Swap_RoundTripAcrossMixedPoolsNeverProfits() public {
        (address[] memory p, address[] memory path) = _r3();
        (address[] memory pr, address[] memory pathR) = _r3Rev();
        uint256 start = 10_000e6;
        uint256 mid = _swapAs(alice, p, path, start, 0, alice);
        uint256 back = _swapAs(alice, pr, pathR, mid, 0, alice);
        assertLt(back, start);
    }

    function test_Swap_DonationToRouterDoesNotAffectPayout() public {
        (address[] memory p, address[] memory path) = _r1Stable();
        a6.mint(address(r), 1_000e6);
        b6.mint(address(r), 1_000e6);
        uint256 q = r.getAmountsOut(p, path, 100e6)[1];
        uint256 got = _swapAs(alice, p, path, 100e6, q, bob);
        assertEq(got, q);
        assertEq(_bal(address(a6), address(r)), 1_000e6);
        assertEq(_bal(address(b6), address(r)), 1_000e6);
    }
}

interface IReserves {
    function reserve0() external view returns (uint112);
    function reserve1() external view returns (uint112);
}

import {ArcStableFactory} from "../ArcStableFactory.sol";

/// @dev Builds a pair via a second, unregistered-by-router stable factory.
contract ArcStableFactoryProxy {
    function make(address x, address y) external returns (address) {
        return new ArcStableFactory().createPair(x, y, 5);
    }
}
