// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2RouterBase} from "./ArcV2.RouterBase.t.sol";
import {MockDec} from "./ArcV2.Base.t.sol";
import {ArcRouterV2, IArcRouterV2Pair} from "../ArcRouterV2.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract ArcV2RouterLiquidityTest is ArcV2RouterBase {
    address internal freshStable;
    address internal freshCp;

    function setUp() public override {
        super.setUp();
        freshStable = address(_mkStable(address(a6), address(c6), 1));
        freshCp = address(_mkCp(address(a6), address(c6), 5));
        vm.startPrank(alice);
        // LP approvals for removal
        MockDec(address(sAB)).approve(address(r), type(uint256).max);
        MockDec(address(cAB)).approve(address(r), type(uint256).max);
        MockDec(freshStable).approve(address(r), type(uint256).max);
        MockDec(freshCp).approve(address(r), type(uint256).max);
        vm.stopPrank();
    }

    function _add(address who, address pair, uint256 d0, uint256 d1, address to)
        internal
        returns (uint256 a0, uint256 a1, uint256 liq)
    {
        vm.prank(who);
        return r.addLiquidity(pair, d0, d1, 0, 0, to, deadline);
    }

    // ------------------------------------------------------------ first deposit

    function _firstDeposit(address pair) internal {
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        uint256 b0 = _bal(p.token0(), alice);
        uint256 b1 = _bal(p.token1(), alice);
        (uint256 a0, uint256 a1, uint256 liq) = _add(alice, pair, 1_000e6, 4_000e6, alice);
        // first deposit takes exactly the desired amounts (no existing ratio)
        assertEq(a0, 1_000e6);
        assertEq(a1, 4_000e6);
        assertEq(liq, Math.sqrt(a0 * a1) - 1000);
        assertEq(MockDec(pair).balanceOf(alice), liq);
        assertEq(b0 - _bal(p.token0(), alice), a0);
        assertEq(b1 - _bal(p.token1(), alice), a1);
        assertEq(p.reserve0(), a0);
        assertEq(p.reserve1(), a1);
        assertEq(_bal(p.token0(), address(r)), 0);
        assertEq(_bal(p.token1(), address(r)), 0);
    }

    function test_AddLiquidity_FirstDeposit_Stable() public {
        _firstDeposit(freshStable);
    }

    function test_AddLiquidity_FirstDeposit_ConstantProduct() public {
        _firstDeposit(freshCp);
    }

    // ------------------------------------------------------------ subsequent deposits

    function _optimalDeposit(address pair) internal {
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        _add(alice, pair, 1_000e6, 1_000e6, lp); // 1:1 pool
        uint256 supply = MockDec(pair).totalSupply();
        // desired token0 is the binding side
        (uint256 q0, uint256 q1) = r.quoteAddLiquidity(pair, 100e6, 500e6);
        assertEq(q0, 100e6);
        assertEq(q1, 100e6);
        uint256 b0 = _bal(p.token0(), bob);
        uint256 b1 = _bal(p.token1(), bob);
        vm.prank(bob);
        (uint256 a0, uint256 a1, uint256 liq) = r.addLiquidity(pair, 100e6, 500e6, 100e6, 100e6, bob, deadline);
        assertEq(a0, 100e6);
        assertEq(a1, 100e6);
        assertEq(liq, supply / 10);
        assertEq(b0 - _bal(p.token0(), bob), 100e6);
        assertEq(b1 - _bal(p.token1(), bob), 100e6, "only optimal side pulled");
        // other side binding
        (q0, q1) = r.quoteAddLiquidity(pair, 500e6, 50e6);
        assertEq(q0, 50e6);
        assertEq(q1, 50e6);
        _add(bob, pair, 500e6, 50e6, bob);
        assertEq(p.reserve0(), 1_150e6);
        assertEq(p.reserve1(), 1_150e6);
        assertEq(_bal(p.token0(), address(r)), 0);
        assertEq(_bal(p.token1(), address(r)), 0);
    }

    function test_AddLiquidity_Subsequent_Stable() public {
        _optimalDeposit(freshStable);
    }

    function test_AddLiquidity_Subsequent_ConstantProduct() public {
        _optimalDeposit(freshCp);
    }

    function test_AddLiquidity_StableImbalancedReservesKeepsRatio() public {
        address pair = address(_mkStable(address(b6), address(c6), 1));
        _seed(pair, address(b6), 1_000e6, address(c6), 1_000_000e6, lp);
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        (uint256 a0, uint256 a1) = r.quoteAddLiquidity(pair, 10_000e6, 10_000e6);
        // deposit keeps the reserve ratio (1:1000) within rounding, never exceeding the desired amounts
        assertLe(a0, 10_000e6);
        assertLe(a1, 10_000e6);
        uint256 r0 = p.reserve0();
        uint256 r1 = p.reserve1();
        assertApproxEqRel(a0 * r1, a1 * r0, 1e12);
        (uint256 e0, uint256 e1,) = _add(alice, pair, 10_000e6, 10_000e6, alice);
        assertEq(e0, a0);
        assertEq(e1, a1);
    }

    function test_AddLiquidity_EmitsNothingButMintsViaPair() public {
        _add(alice, freshStable, 1_000e6, 1_000e6, alice);
        uint256 supply = MockDec(freshStable).totalSupply();
        _add(bob, freshStable, 10e6, 10e6, bob);
        assertEq(MockDec(freshStable).balanceOf(bob), supply / 100);
    }

    // ------------------------------------------------------------ add reverts

    function test_AddLiquidity_RevertsSlippageMins() public {
        _add(alice, freshStable, 1_000e6, 1_000e6, alice);
        vm.prank(bob);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.addLiquidity(freshStable, 100e6, 50e6, 100e6, 0, bob, deadline); // token0 optimal is 50
        vm.prank(bob);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.addLiquidity(freshStable, 100e6, 100e6, 0, 100e6 + 1, bob, deadline);
    }

    function test_AddLiquidity_RevertsZeroAmounts() public {
        vm.startPrank(alice);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.addLiquidity(freshStable, 0, 1e6, 0, 0, alice, deadline);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.addLiquidity(freshCp, 1e6, 0, 0, 0, alice, deadline);
        vm.stopPrank();
    }

    function test_AddLiquidity_RevertsInvalidPairAndDeadline() public {
        vm.startPrank(alice);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.addLiquidity(makeAddr("x"), 1e6, 1e6, 0, 0, alice, deadline);
        vm.warp(deadline + 1);
        vm.expectRevert(ArcRouterV2.Expired.selector);
        r.addLiquidity(freshStable, 1e6, 1e6, 0, 0, alice, deadline);
        vm.stopPrank();
    }

    function test_AddLiquidity_RevertsRecipientPairRouterZeroTokens() public {
        address[8] memory bad = [
            address(0), address(r), freshStable, freshCp, address(sAB), address(cBC), address(a6), address(c6)
        ];
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(alice);
            vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
            r.addLiquidity(freshStable, 1_000e6, 1_000e6, 0, 0, bad[i], deadline);
        }
        vm.prank(alice);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.addLiquidity(freshCp, 1_000e6, 1_000e6, 0, 0, freshCp, deadline);
    }

    function test_AddLiquidity_RevertsWithoutApproval() public {
        address carol = makeAddr("carol");
        a6.mint(carol, 1_000e6);
        c6.mint(carol, 1_000e6);
        vm.prank(carol);
        vm.expectRevert();
        r.addLiquidity(freshStable, 1_000e6, 1_000e6, 0, 0, carol, deadline);
    }

    function test_QuoteAddLiquidity_Reverts() public {
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.quoteAddLiquidity(alice, 1, 1);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.quoteAddLiquidity(freshStable, 0, 1);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.quoteAddLiquidity(freshCp, 1, 0);
    }

    function test_QuoteAddLiquidity_EmptyPoolReturnsDesired() public view {
        (uint256 a0, uint256 a1) = r.quoteAddLiquidity(freshStable, 123, 456);
        assertEq(a0, 123);
        assertEq(a1, 456);
    }

    function test_AddLiquidity_FirstDepositTooSmallReverts() public {
        vm.prank(alice);
        vm.expectRevert(); // pair reverts InsufficientLiquidity: sqrt(1000*1000) <= MINIMUM_LIQUIDITY
        r.addLiquidity(freshStable, 1000, 1000, 0, 0, alice, deadline);
    }

    // ------------------------------------------------------------ remove

    function _removeHalf(address pair) internal {
        IArcRouterV2Pair p = IArcRouterV2Pair(pair);
        (,, uint256 liq) = _add(alice, pair, 2_000e6, 2_000e6, alice);
        uint256 supply = MockDec(pair).totalSupply();
        uint256 res0 = p.reserve0();
        uint256 res1 = p.reserve1();
        uint256 e0 = Math.mulDiv(liq / 2, res0, supply);
        uint256 e1 = Math.mulDiv(liq / 2, res1, supply);
        uint256 b0 = _bal(p.token0(), bob);
        uint256 b1 = _bal(p.token1(), bob);
        vm.prank(alice);
        (uint256 a0, uint256 a1) = r.removeLiquidity(pair, liq / 2, e0, e1, bob, deadline);
        assertEq(a0, e0);
        assertEq(a1, e1);
        assertEq(_bal(p.token0(), bob) - b0, e0);
        assertEq(_bal(p.token1(), bob) - b1, e1);
        assertEq(MockDec(pair).balanceOf(alice), liq - liq / 2);
        assertEq(MockDec(pair).balanceOf(address(r)), 0);
        assertEq(MockDec(pair).balanceOf(pair), 0);
        assertEq(p.reserve0(), res0 - e0);
        assertEq(_bal(p.token0(), address(r)), 0);
        assertEq(_bal(p.token1(), address(r)), 0);
    }

    function test_RemoveLiquidity_Stable() public {
        _removeHalf(freshStable);
    }

    function test_RemoveLiquidity_ConstantProduct() public {
        _removeHalf(freshCp);
    }

    function test_RemoveLiquidity_ExistingPoolsViaRouter() public {
        // lp holds shares in the seeded pools; approve and withdraw everything it owns
        uint256 s = sAB.balanceOf(lp);
        vm.startPrank(lp);
        sAB.approve(address(r), s);
        (uint256 a0, uint256 a1) = r.removeLiquidity(address(sAB), s, 0, 0, lp, deadline);
        vm.stopPrank();
        assertGt(a0, 0);
        assertGt(a1, 0);
        assertEq(sAB.balanceOf(lp), 0);
        _assertSynced(address(sAB));
    }

    function test_RemoveLiquidity_RevertsSlippageMins() public {
        (,, uint256 liq) = _add(alice, freshStable, 2_000e6, 2_000e6, alice);
        vm.startPrank(alice);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.removeLiquidity(freshStable, liq / 2, 2_000e6, 0, alice, deadline);
        vm.expectRevert(ArcRouterV2.Slippage.selector);
        r.removeLiquidity(freshStable, liq / 2, 0, 2_000e6, alice, deadline);
        vm.stopPrank();
    }

    function test_RemoveLiquidity_RevertsZeroInvalidAndExpired() public {
        (,, uint256 liq) = _add(alice, freshStable, 2_000e6, 2_000e6, alice);
        vm.startPrank(alice);
        vm.expectRevert(ArcRouterV2.ZeroAmount.selector);
        r.removeLiquidity(freshStable, 0, 0, 0, alice, deadline);
        vm.expectRevert(ArcRouterV2.InvalidPair.selector);
        r.removeLiquidity(makeAddr("x"), liq, 0, 0, alice, deadline);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.removeLiquidity(freshStable, liq, 0, 0, freshStable, deadline);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.removeLiquidity(freshStable, liq, 0, 0, address(r), deadline);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.removeLiquidity(freshStable, liq, 0, 0, address(0), deadline);
        vm.expectRevert(ArcRouterV2.InvalidRecipient.selector);
        r.removeLiquidity(freshStable, liq, 0, 0, address(a6), deadline);
        vm.warp(deadline + 1);
        vm.expectRevert(ArcRouterV2.Expired.selector);
        r.removeLiquidity(freshStable, liq, 0, 0, alice, deadline);
        vm.stopPrank();
    }

    function test_RemoveLiquidity_RevertsMoreThanBalanceOrNoApproval() public {
        (,, uint256 liq) = _add(alice, freshCp, 2_000e6, 2_000e6, alice);
        vm.prank(alice);
        vm.expectRevert();
        r.removeLiquidity(freshCp, liq + 1, 0, 0, alice, deadline);
        // bob has no shares / no approval
        vm.prank(bob);
        vm.expectRevert();
        r.removeLiquidity(freshCp, 1, 0, 0, bob, deadline);
    }

    // ------------------------------------------------------------ properties

    function testFuzz_AddThenRemove_NeverProfits(bool stable, uint256 d0, uint256 d1, uint256 frac) public {
        address pair = stable ? freshStable : freshCp;
        _add(lp, pair, 1_000_000e6, 1_000_000e6, lp);
        d0 = bound(d0, 1e6, 500_000e6);
        d1 = bound(d1, 1e6, 500_000e6);
        uint256 b0 = _bal(address(a6), alice);
        uint256 b1 = _bal(address(c6), alice);
        (,, uint256 liq) = _add(alice, pair, d0, d1, alice);
        frac = bound(frac, 1, liq);
        vm.prank(alice);
        r.removeLiquidity(pair, liq, 0, 0, alice, deadline);
        assertLe(_bal(address(a6), alice), b0, "profit token0");
        assertLe(_bal(address(c6), alice), b1, "profit token1");
        assertEq(_bal(address(a6), address(r)), 0);
        assertEq(_bal(address(c6), address(r)), 0);
    }

    function testFuzz_QuoteAddMatchesExecution(bool stable, uint256 d0, uint256 d1) public {
        address pair = stable ? freshStable : freshCp;
        _add(lp, pair, 777_000e6, 333_000e6, lp);
        d0 = bound(d0, 1e6, 100_000e6);
        d1 = bound(d1, 1e6, 100_000e6);
        (uint256 q0, uint256 q1) = r.quoteAddLiquidity(pair, d0, d1);
        (uint256 a0, uint256 a1,) = _add(alice, pair, d0, d1, alice);
        assertEq(a0, q0);
        assertEq(a1, q1);
        assertLe(a0, d0);
        assertLe(a1, d1);
    }
}
