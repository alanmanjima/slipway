// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcV2Base, MockDec} from "./ArcV2.Base.t.sol";
import {ArcStablePair} from "../ArcStablePair.sol";
import {ArcStableFactory} from "../ArcStableFactory.sol";

contract ArcV2StableFactoryTest is ArcV2Base {
    function test_CreatePair_RegistersBothOrders() public {
        address pair = sF.createPair(address(a6), address(b6), 1);
        assertEq(sF.getPair(address(a6), address(b6), 1), pair);
        assertEq(sF.getPair(address(b6), address(a6), 1), pair);
        assertTrue(sF.isPair(pair));
        assertEq(sF.allPairsLength(), 1);
        assertEq(sF.allPairs(0), pair);
        ArcStablePair p = ArcStablePair(pair);
        assertEq(p.factory(), address(sF));
        assertEq(p.feeBps(), 1);
        assertTrue(p.token0() < p.token1());
    }

    function test_CreatePair_ReversedInputProducesSortedTokens() public {
        address pair = sF.createPair(address(b6), address(a6), 5);
        (address lo, address hi) = address(a6) < address(b6) ? (address(a6), address(b6)) : (address(b6), address(a6));
        assertEq(ArcStablePair(pair).token0(), lo);
        assertEq(ArcStablePair(pair).token1(), hi);
    }

    function test_CreatePair_EmitsPairCreated() public {
        (address lo, address hi) = address(a6) < address(b6) ? (address(a6), address(b6)) : (address(b6), address(a6));
        address predicted = vm.computeCreateAddress(address(sF), vm.getNonce(address(sF)));
        vm.expectEmit(true, true, false, true, address(sF));
        emit ArcStableFactory.PairCreated(lo, hi, 5, predicted, 1);
        address pair = sF.createPair(address(b6), address(a6), 5);
        assertEq(pair, predicted);
    }

    function test_CreatePair_BothFeeTiersCoexist() public {
        address p1 = sF.createPair(address(a6), address(b6), 1);
        address p5 = sF.createPair(address(a6), address(b6), 5);
        assertTrue(p1 != p5);
        assertEq(sF.allPairsLength(), 2);
        assertEq(ArcStablePair(p1).feeBps(), 1);
        assertEq(ArcStablePair(p5).feeBps(), 5);
    }

    function test_CreatePair_PermissionlessAnyCaller() public {
        vm.prank(alice);
        address pair = sF.createPair(address(a6), address(d18), 5);
        assertTrue(sF.isPair(pair));
    }

    function test_CreatePair_RevertsDuplicateAnyOrder() public {
        sF.createPair(address(a6), address(b6), 1);
        vm.expectRevert(ArcStableFactory.PairExists.selector);
        sF.createPair(address(a6), address(b6), 1);
        vm.expectRevert(ArcStableFactory.PairExists.selector);
        sF.createPair(address(b6), address(a6), 1);
    }

    function test_CreatePair_RevertsIdenticalTokens() public {
        vm.expectRevert(ArcStableFactory.IdenticalTokens.selector);
        sF.createPair(address(a6), address(a6), 1);
    }

    function test_CreatePair_RevertsZeroAddress() public {
        vm.expectRevert(ArcStableFactory.ZeroAddress.selector);
        sF.createPair(address(0), address(a6), 1);
        vm.expectRevert(ArcStableFactory.ZeroAddress.selector);
        sF.createPair(address(a6), address(0), 1);
    }

    function test_CreatePair_OnlyFeesOneAndFive() public {
        uint256[7] memory bad = [uint256(0), 2, 3, 4, 30, 100, 10_000];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(ArcStableFactory.InvalidFee.selector);
            sF.createPair(address(a6), address(b6), bad[i]);
        }
        sF.createPair(address(a6), address(b6), 1);
        sF.createPair(address(a6), address(b6), 5);
    }

    function testFuzz_CreatePair_RejectsAnyOtherFee(uint256 fee) public {
        vm.assume(fee != 1 && fee != 5);
        vm.expectRevert(ArcStableFactory.InvalidFee.selector);
        sF.createPair(address(a6), address(b6), fee);
    }

    function test_CreatePair_RejectsDecimalsAbove18() public {
        MockDec d19 = new MockDec("X", "X", 19);
        vm.expectRevert(ArcStablePair.InvalidDecimals.selector);
        sF.createPair(address(d19), address(a6), 1);
        MockDec d255 = new MockDec("Y", "Y", 255);
        vm.expectRevert(ArcStablePair.InvalidDecimals.selector);
        sF.createPair(address(a6), address(d255), 5);
        assertEq(sF.allPairsLength(), 0);
    }

    function test_CreatePair_Accepts18AndZeroDecimals() public {
        MockDec d0 = new MockDec("Z", "Z", 0);
        address p = sF.createPair(address(d0), address(d18), 5);
        assertTrue(sF.isPair(p));
        ArcStablePair sp = ArcStablePair(p);
        uint256 s0 = sp.token0() == address(d0) ? sp.decimals0() : sp.decimals1();
        assertEq(s0, 1);
    }

    function test_CreatePair_RevertsOnNonTokenAddress() public {
        // an EOA has no decimals(): pair construction fails and nothing is registered
        vm.expectRevert();
        sF.createPair(alice, address(a6), 1);
        assertEq(sF.allPairsLength(), 0);
    }

    function test_AllPairs_TracksIndex() public {
        address p0 = sF.createPair(address(a6), address(b6), 1);
        address p1 = sF.createPair(address(a6), address(c6), 1);
        address p2 = sF.createPair(address(b6), address(c6), 5);
        assertEq(sF.allPairsLength(), 3);
        assertEq(sF.allPairs(0), p0);
        assertEq(sF.allPairs(1), p1);
        assertEq(sF.allPairs(2), p2);
        assertFalse(sF.isPair(address(this)));
    }

    function test_IsPair_NotSharedWithConstantProductFactory() public {
        address sp = sF.createPair(address(a6), address(b6), 5);
        address cp = cpF.createPair(address(a6), address(b6), 5);
        assertTrue(sF.isPair(sp));
        assertFalse(sF.isPair(cp));
        assertTrue(cpF.isPair(cp));
        assertFalse(cpF.isPair(sp));
    }
}
