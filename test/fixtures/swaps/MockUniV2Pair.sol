// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20TransferLike {
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @notice Small V2-pair-shaped fixture for Settler swap-introspection tests.
contract MockUniV2Pair {
    address internal immutable TOKEN0;
    address internal immutable TOKEN1;

    uint112 internal reserve0;
    uint112 internal reserve1;

    constructor(address token0_, address token1_) {
        TOKEN0 = token0_;
        TOKEN1 = token1_;
    }

    function token0() external view returns (address) {
        return TOKEN0;
    }

    function token1() external view returns (address) {
        return TOKEN1;
    }

    function setReserves(uint112 reserve0_, uint112 reserve1_) external {
        reserve0 = reserve0_;
        reserve1 = reserve1_;
    }

    function getReserves() external view returns (uint112, uint112, uint32) {
        return (reserve0, reserve1, 0);
    }

    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata) external {
        if (amount0Out != 0) {
            require(IERC20TransferLike(TOKEN0).transfer(to, amount0Out), "TOKEN0_TRANSFER_FAILED");
        }
        if (amount1Out != 0) {
            require(IERC20TransferLike(TOKEN1).transfer(to, amount1Out), "TOKEN1_TRANSFER_FAILED");
        }
    }
}
