// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20TransferFromPoolLike {
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @notice Small V3-pool-shaped fixture for Settler swap-introspection tests.
contract MockUniV3Pool {
    uint160 internal sqrtPriceX96;
    address internal outputToken;
    uint256 internal amountOut;

    function setSwapState(uint160 sqrtPriceX96_, address outputToken_, uint256 amountOut_) external {
        sqrtPriceX96 = sqrtPriceX96_;
        outputToken = outputToken_;
        amountOut = amountOut_;
    }

    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool) {
        return (sqrtPriceX96, 0, 0, 0, 0, 0, true);
    }

    function swap(address recipient, bool zeroForOne, int256 amountSpecified, uint160, bytes calldata)
        external
        returns (int256 amount0, int256 amount1)
    {
        require(amountSpecified > 0, "ONLY_EXACT_INPUT");
        require(IERC20TransferFromPoolLike(outputToken).transfer(recipient, amountOut), "OUTPUT_TRANSFER_FAILED");
        if (zeroForOne) {
            // forge-lint: disable-next-line(unsafe-typecast)
            return (amountSpecified, -int256(amountOut));
        }
        // forge-lint: disable-next-line(unsafe-typecast)
        return (-int256(amountOut), amountSpecified);
    }
}
