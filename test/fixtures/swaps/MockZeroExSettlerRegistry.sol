// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Small 0x deployer/registry-shaped mock for assertion regression tests.
contract MockZeroExSettlerRegistry {
    mapping(uint256 => address) public ownerOf;
    mapping(uint128 => address) public prev;

    function setOwnerOf(uint256 tokenId, address owner) external {
        ownerOf[tokenId] = owner;
    }

    function setPrev(uint128 featureId, address previous) external {
        prev[featureId] = previous;
    }
}
