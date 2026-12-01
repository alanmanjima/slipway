// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {ArcPair} from "./ArcPair.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @notice Permissionless registry of pools separated by token pair and immutable fee tier.
contract ArcFactory is ReentrancyGuard {
    mapping(address => mapping(address => mapping(uint256 => address))) public getPair;
    mapping(address => bool) public isPair;
    address[] public allPairs;

    error IdenticalTokens();
    error ZeroAddress();
    error InvalidFee();
    error PairExists();

    event PairCreated(address indexed token0, address indexed token1, uint256 feeBps, address pair, uint256 index);

    /// @notice Create a pool for distinct nonzero tokens at a supported fee tier (5, 30 or 100 bps).
    /// @return pair Address of the newly deployed pool; both token orders resolve to it.
    function createPair(address tokenA, address tokenB, uint256 feeBps) external nonReentrant returns (address pair) {
        if (tokenA == tokenB) revert IdenticalTokens();
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        if (token0 == address(0)) revert ZeroAddress();
        if (feeBps != 5 && feeBps != 30 && feeBps != 100) revert InvalidFee();
        if (getPair[token0][token1][feeBps] != address(0)) revert PairExists();
        pair = address(new ArcPair(token0, token1, feeBps));
        getPair[token0][token1][feeBps] = pair;
        getPair[token1][token0][feeBps] = pair;
        isPair[pair] = true;
        allPairs.push(pair);
        emit PairCreated(token0, token1, feeBps, pair, allPairs.length);
    }

    /// @notice Return the number of pools created by this factory.
    function allPairsLength() external view returns (uint256) {
        return allPairs.length;
    }
}
