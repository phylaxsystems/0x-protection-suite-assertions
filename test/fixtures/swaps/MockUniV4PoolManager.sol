// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20TransferFromManagerLike {
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @notice Small V4 PoolManager-shaped fixture for Settler swap-introspection tests.
contract MockUniV4PoolManager {
    struct PoolKey {
        address token0;
        address token1;
        uint24 fee;
        int24 tickSpacing;
        address hooks;
    }

    struct SwapParams {
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
    }

    mapping(bytes32 => bytes32) internal slots;
    address internal outputToken;
    uint256 internal amountOut;

    function setExtsload(bytes32 slot, bytes32 value) external {
        slots[slot] = value;
    }

    function setOutput(address outputToken_, uint256 amountOut_) external {
        outputToken = outputToken_;
        amountOut = amountOut_;
    }

    function extsload(bytes32 slot) external view returns (bytes32 value) {
        return slots[slot];
    }

    function swap(PoolKey calldata, SwapParams calldata params, bytes calldata) external returns (int256 balanceDelta) {
        require(params.amountSpecified < 0, "ONLY_EXACT_INPUT");
        require(IERC20TransferFromManagerLike(outputToken).transfer(msg.sender, amountOut), "OUTPUT_TRANSFER_FAILED");

        int128 amountIn = int128(-params.amountSpecified);
        // forge-lint: disable-next-line(unsafe-typecast)
        int128 out = int128(int256(amountOut));
        if (params.zeroForOne) {
            return _packDelta(-amountIn, out);
        }
        return _packDelta(out, -amountIn);
    }

    function _packDelta(int128 amount0, int128 amount1) internal pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return (int256(amount0) << 128) | int256(uint256(uint128(amount1)));
    }
}
