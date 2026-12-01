// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcTestBase, MockERC20} from "./Arc.Base.t.sol";
import {ArcPair} from "../ArcPair.sol";
import {ArcFactory} from "../ArcFactory.sol";

contract ArcPairTest is ArcTestBase {
    ArcPair internal pair;
    MockERC20 internal t0;
    MockERC20 internal t1;
    address internal sink = makeAddr("sink");

    function setUp() public override {
        super.setUp();
        pair = _newPair(30);
        t0 = MockERC20(pair.token0());
        t1 = MockERC20(pair.token1());
    }

    function _out(ArcPair p, uint256 rIn, uint256 rOut, uint256 amtIn) internal view returns (uint256) {
        uint256 inFee = amtIn * (10000 - p.feeBps());
        return inFee * rOut / (rIn * 10000 + inFee);
    }

    // ------------------------------------------------------------ factory

    function test_Factory_CreatePairRegistersBothOrders() public {
        address a = address(0x1111);
        address b = address(0x2222);
        address predicted = vm.computeCreateAddress(address(factory), 1 + factory.allPairsLength());
        vm.expectEmit(true, true, false, true, address(factory));
        emit ArcFactory.PairCreated(a, b, 5, predicted, factory.allPairsLength() + 1);
        address p = factory.createPair(b, a, 5); // reversed order input
        assertEq(p, predicted);
        assertEq(factory.getPair(a, b, 5), p);
        assertEq(factory.getPair(b, a, 5), p);
        assertTrue(factory.isPair(p));
        assertEq(factory.allPairs(factory.allPairsLength() - 1), p);
        ArcPair ap = ArcPair(p);
        assertEq(ap.token0(), a);
        assertEq(ap.token1(), b);
        assertEq(ap.feeBps(), 5);
        assertEq(ap.factory(), address(factory));
    }

    function test_Factory_DistinctFeeTiersGetDistinctPairs() public {
        address p5 = factory.createPair(address(usdc), address(stable), 5);
        address p100 = factory.createPair(address(usdc), address(stable), 100);
        assertTrue(p5 != p100);
        assertTrue(p5 != address(pair) && p100 != address(pair));
        assertEq(factory.allPairsLength(), 3);
    }

    function test_Factory_Reverts() public {
        vm.expectRevert(ArcFactory.IdenticalTokens.selector);
        factory.createPair(address(usdc), address(usdc), 30);
        vm.expectRevert(ArcFactory.ZeroAddress.selector);
        factory.createPair(address(0), address(usdc), 30);
        vm.expectRevert(ArcFactory.InvalidFee.selector);
        factory.createPair(address(usdc), address(0x99), 31);
        vm.expectRevert(ArcFactory.PairExists.selector);
        factory.createPair(address(usdc), address(stable), 30);
        vm.expectRevert(ArcFactory.PairExists.selector);
        factory.createPair(address(stable), address(usdc), 30);
    }

    function test_Pair_ConstructorReverts() public {
        vm.expectRevert(ArcPair.InvalidTokens.selector);
        new ArcPair(address(0), address(1), 30);
        vm.expectRevert(ArcPair.InvalidTokens.selector);
        new ArcPair(address(2), address(1), 30);
        vm.expectRevert(ArcPair.InvalidTokens.selector);
        new ArcPair(address(1), address(1), 30);
        vm.expectRevert(ArcPair.InvalidFee.selector);
        new ArcPair(address(1), address(2), 10);
    }

    // ------------------------------------------------------------ mint

    function test_Mint_FirstDepositLocksMinimumLiquidity() public {
        t0.mint(address(pair), 4_000e6);
        t1.mint(address(pair), 1_000e6);
        vm.expectEmit(true, false, false, true, address(pair));
        emit ArcPair.Mint(address(this), 4_000e6, 1_000e6);
        uint256 lp = pair.mint(alice);
        assertEq(lp, 2_000e6 - 1000); // sqrt(4e9*1e9)=2e9
        assertEq(pair.balanceOf(alice), lp);
        assertEq(pair.balanceOf(DEAD), 1000);
        assertEq(pair.totalSupply(), 2_000e6);
        assertEq(pair.reserve0(), 4_000e6);
        assertEq(pair.reserve1(), 1_000e6);
    }

    function test_Mint_SecondDepositProportional() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        uint256 supply = pair.totalSupply();
        t0.mint(address(pair), 100e6);
        t1.mint(address(pair), 100e6);
        uint256 lp = pair.mint(sink);
        assertEq(lp, supply / 10);
        assertEq(pair.reserve0(), 1_100e6);
    }

    function test_Mint_UnbalancedDepositUsesMinSide() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        uint256 supply = pair.totalSupply();
        t0.mint(address(pair), 100e6);
        t1.mint(address(pair), 300e6); // 200 excess donated
        assertEq(pair.mint(sink), supply / 10);
    }

    function test_Mint_RevertsBelowMinimumLiquidity() public {
        t0.mint(address(pair), 1000);
        t1.mint(address(pair), 1000); // sqrt = 1000 -> not > MINIMUM_LIQUIDITY
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.mint(alice);
    }

    function test_Mint_RevertsZeroDepositAfterInit() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.mint(sink);
    }

    function test_Mint_RevertsInvalidRecipient() public {
        t0.mint(address(pair), 1_000e6);
        t1.mint(address(pair), 1_000e6);
        address[4] memory bad = [address(0), address(pair), address(t0), address(t1)];
        for (uint256 i; i < 4; ++i) {
            vm.expectRevert(ArcPair.InvalidRecipient.selector);
            pair.mint(bad[i]);
        }
    }

    function test_Mint_RevertsReserveOverflow() public {
        t0.mint(address(pair), uint256(type(uint112).max) + 1);
        t1.mint(address(pair), 1_000e6);
        vm.expectRevert(ArcPair.ReserveOverflow.selector);
        pair.mint(alice);
    }

    // ------------------------------------------------------------ burn

    function test_Burn_ReturnsProRataAndEmits() public {
        uint256 lp = _seedPair(pair, 4_000e6, 1_000e6, alice);
        uint256 supply = pair.totalSupply();
        vm.prank(alice);
        pair.transfer(address(pair), lp);
        uint256 e0 = lp * 4_000e6 / supply;
        uint256 e1 = lp * 1_000e6 / supply;
        vm.expectEmit(true, true, false, true, address(pair));
        emit ArcPair.Burn(address(this), e0, e1, sink);
        (uint256 a0, uint256 a1) = pair.burn(sink);
        assertEq(a0, e0);
        assertEq(a1, e1);
        assertEq(t0.balanceOf(sink), e0);
        assertEq(t1.balanceOf(sink), e1);
        assertEq(pair.balanceOf(alice), 0);
        assertEq(pair.totalSupply(), 1000);
        assertEq(pair.reserve0(), 4_000e6 - e0);
    }

    function test_Burn_RevertsWithoutLpAndBadRecipient() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.burn(sink);
        vm.expectRevert(ArcPair.InvalidRecipient.selector);
        pair.burn(address(0));
    }

    function test_Burn_RevertsWhenSupplyZero() public {
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.burn(sink);
    }

    function test_Burn_RevertsWhenAmountRoundsToZero() public {
        // asymmetric pool: 1 LP unit is worth <1 wei of token1
        _seedPair(pair, 1_000_000e6 * 1_000_000, 2_000_000, alice);
        vm.prank(alice);
        pair.transfer(address(pair), 1);
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.burn(sink);
    }

    // ------------------------------------------------------------ swap

    function test_Swap_HappyPathBothDirections() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        uint256 out = _out(pair, 1_000e6, 1_000e6, 10e6);
        t0.mint(address(pair), 10e6);
        vm.expectEmit(true, true, false, true, address(pair));
        emit ArcPair.Swap(address(this), 10e6, 0, 0, out, sink);
        pair.swap(0, out, sink);
        assertEq(t1.balanceOf(sink), out);
        assertEq(pair.reserve0(), 1_010e6);
        assertEq(pair.reserve1(), 1_000e6 - out);

        uint256 out2 = _out(pair, pair.reserve1(), pair.reserve0(), 5e6);
        t1.mint(address(pair), 5e6);
        pair.swap(out2, 0, sink);
        assertEq(t0.balanceOf(sink), out2);
    }

    function test_Swap_ExactBoundary() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        uint256 out = _out(pair, 1_000e6, 1_000e6, 10e6);
        t0.mint(address(pair), 10e6);
        vm.expectRevert(ArcPair.InvariantViolation.selector);
        pair.swap(0, out + 1, sink);
        pair.swap(0, out, sink);
    }

    function test_Swap_Reverts() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        vm.expectRevert(ArcPair.InsufficientInput.selector);
        pair.swap(0, 0, sink);
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.swap(1_000e6, 0, sink);
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.swap(0, 1_000e6 + 1, sink);
        vm.expectRevert(ArcPair.InsufficientInput.selector); // no input paid
        pair.swap(0, 1, sink);
        vm.expectRevert(ArcPair.InvalidRecipient.selector);
        pair.swap(0, 1, address(t0));
        vm.expectRevert(ArcPair.InvalidRecipient.selector);
        pair.swap(0, 1, address(pair));
    }

    function test_Swap_RevertsWhenPayingWrongSide() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        t0.mint(address(pair), 10e6);
        vm.expectRevert(ArcPair.InvariantViolation.selector);
        pair.swap(10e6, 0, sink); // pay token0, ask token0
    }

    function test_Swap_OnEmptyPoolReverts() public {
        vm.expectRevert(ArcPair.InsufficientLiquidity.selector);
        pair.swap(0, 1, sink);
    }

    // ------------------------------------------------------------ skim / sync

    function test_Skim_SendsExcessLeavesReserves() public {
        _seedPair(pair, 1_000e6, 1_000e6, alice);
        t0.mint(address(pair), 7e6);
        t1.mint(address(pair), 3e6);
        pair.skim(sink);
        assertEq(t0.balanceOf(sink), 7e6);
        assertEq(t1.balanceOf(sink), 3e6);
        assertEq(pair.reserve0(), 1_000e6);
        vm.expectRevert(ArcPair.InvalidRecipient.selector);
        pair.skim(address(0));
    }

    function test_Sync_UpdatesReservesOnlyWhenInitialized() public {
        t0.mint(address(pair), 5e6);
        vm.expectRevert(ArcPair.UninitializedPair.selector);
        pair.sync();
        // pre-init donation is skimmable
        pair.skim(sink);
        assertEq(t0.balanceOf(sink), 5e6);

        _seedPair(pair, 1_000e6, 1_000e6, alice);
        t0.mint(address(pair), 50e6);
        pair.sync();
        assertEq(pair.reserve0(), 1_050e6);
    }

    // ------------------------------------------------------------ fuzz across fee tiers

    function _tierPair(uint256 tier) internal returns (ArcPair p, uint256 fee) {
        uint256[3] memory fees = [uint256(5), 30, 100];
        fee = fees[tier % 3];
        p = fee == 30 ? pair : _newPair(fee);
    }

    function testFuzz_SwapKNeverDecreasesAndMaxOutIsTight(uint256 tier, uint256 r0, uint256 r1, uint256 amtIn, bool zeroForOne)
        public
    {
        (ArcPair p,) = _tierPair(tier);
        r0 = bound(r0, 1e6, 1e27);
        r1 = bound(r1, 1e6, 1e27);
        _seedPair(p, r0, r1, alice);
        (uint256 rIn, uint256 rOut) = zeroForOne ? (r0, r1) : (r1, r0);
        amtIn = bound(amtIn, 1, rIn * 10);
        uint256 out = _out(p, rIn, rOut, amtIn);
        vm.assume(out > 0);
        uint256 kBefore = r0 * r1;

        MockERC20(zeroForOne ? p.token0() : p.token1()).mint(address(p), amtIn);
        if (out + 1 < rOut) {
            uint256 snap = vm.snapshotState();
            vm.expectRevert(); // one more wei out breaks the fee-adjusted invariant
            p.swap(zeroForOne ? 0 : out + 1, zeroForOne ? out + 1 : 0, sink);
            vm.revertToState(snap);
        }
        p.swap(zeroForOne ? 0 : out, zeroForOne ? out : 0, sink);
        assertGe(uint256(p.reserve0()) * p.reserve1(), kBefore, "k non-decreasing");
        assertEq(MockERC20(zeroForOne ? p.token1() : p.token0()).balanceOf(sink), out);
    }

    function testFuzz_MintBurnRoundTripNeverProfits(uint256 tier, uint256 a0, uint256 a1, uint256 b0, uint256 b1) public {
        (ArcPair p,) = _tierPair(tier);
        a0 = bound(a0, 1e6, 1e27);
        a1 = bound(a1, 1e6, 1e27);
        _seedPair(p, a0, a1, alice);
        b0 = bound(b0, 1e6, 1e27);
        b1 = bound(b1, 1e6, 1e27);
        MockERC20(p.token0()).mint(address(p), b0);
        MockERC20(p.token1()).mint(address(p), b1);
        uint256 lp;
        try p.mint(sink) returns (uint256 l) {
            lp = l;
        } catch {
            return; // dust deposit minting zero LP must revert; nothing else to assert
        }

        vm.prank(sink);
        p.transfer(address(p), lp);
        try p.burn(sink) returns (uint256 o0, uint256 o1) {
            assertLe(o0, b0, "no free token0");
            assertLe(o1, b1, "no free token1");
        } catch {
            // dust LP burning to zero on one side is a permitted revert
        }
        assertEq(p.balanceOf(DEAD), 1000);
        assertGe(MockERC20(p.token0()).balanceOf(address(p)), p.reserve0());
        assertGe(MockERC20(p.token1()).balanceOf(address(p)), p.reserve1());
    }

    function testFuzz_FirstMintLiquidityIsSqrtMinusMin(uint256 tier, uint256 a0, uint256 a1) public {
        (ArcPair p,) = _tierPair(tier);
        a0 = bound(a0, 1e4, 1e30);
        a1 = bound(a1, 1e4, 1e30);
        uint256 lp = _seedPair(p, a0, a1, alice);
        assertEq(lp + 1000, p.totalSupply());
        assertEq(p.balanceOf(DEAD), 1000);
        assertLe((lp + 1000) * (lp + 1000), a0 * a1);
        assertGt((lp + 1001) * (lp + 1001), a0 * a1);
    }
}
