// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcStablePair} from "./ArcStablePair.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Permissionless registry of stable pools with permanently fixed 1 or 5 bps fees.
contract ArcStableFactory is ReentrancyGuard {
    mapping(address => mapping(address => mapping(uint256 => address))) public getPair;
    mapping(address => bool) public isPair;
    address[] public allPairs;

    error IdenticalTokens();
    error ZeroAddress();
    error InvalidFee();
    error PairExists();

    event PairCreated(address indexed token0, address indexed token1, uint256 feeBps, address pair, uint256 index);

    /// @notice Create a stable pool; both token orders resolve to the same address.
    function createPair(address tokenA, address tokenB, uint256 feeBps) external nonReentrant returns (address pair) {
        if (tokenA == tokenB) revert IdenticalTokens();
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        if (token0 == address(0)) revert ZeroAddress();
        if (feeBps != 1 && feeBps != 5) revert InvalidFee();
        if (getPair[token0][token1][feeBps] != address(0)) revert PairExists();
        pair = address(new ArcStablePair(token0, token1, feeBps));
        getPair[token0][token1][feeBps] = pair;
        getPair[token1][token0][feeBps] = pair;
        isPair[pair] = true;
        allPairs.push(pair);
        emit PairCreated(token0, token1, feeBps, pair, allPairs.length);
    }

    function allPairsLength() external view returns (uint256) {
        return allPairs.length;
    }
}
