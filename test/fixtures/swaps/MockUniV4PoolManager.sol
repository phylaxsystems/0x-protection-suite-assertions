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

    event Swap(
        bytes32 indexed id,
        address indexed sender,
        int128 amount0,
        int128 amount1,
        uint160 sqrtPriceX96,
        uint128 liquidity,
        int24 tick,
        uint24 fee
    );

    mapping(bytes32 => bytes32) internal slots;
    address internal outputToken;
    uint256 internal amountOut;
    address[] internal outputTokenSequence;
    uint256[] internal amountOutSequence;
    uint256 internal swapCursor;

    function setExtsload(bytes32 slot, bytes32 value) external {
        slots[slot] = value;
    }

    function setOutput(address outputToken_, uint256 amountOut_) external {
        outputToken = outputToken_;
        amountOut = amountOut_;
        delete outputTokenSequence;
        delete amountOutSequence;
        swapCursor = 0;
    }

    function setOutputSequence(address[] calldata outputTokens, uint256[] calldata amountsOut) external {
        require(outputTokens.length == amountsOut.length, "BAD_OUTPUT_SEQUENCE");

        delete outputTokenSequence;
        delete amountOutSequence;
        for (uint256 i; i < outputTokens.length; ++i) {
            outputTokenSequence.push(outputTokens[i]);
            amountOutSequence.push(amountsOut[i]);
        }
        swapCursor = 0;
    }

    function extsload(bytes32 slot) external view returns (bytes32 value) {
        return slots[slot];
    }

    function swap(PoolKey calldata key, SwapParams calldata params, bytes calldata)
        external
        returns (int256 balanceDelta)
    {
        require(params.amountSpecified < 0, "ONLY_EXACT_INPUT");
        (address currentOutputToken, uint256 currentAmountOut) = _nextOutput();
        require(
            IERC20TransferFromManagerLike(currentOutputToken).transfer(msg.sender, currentAmountOut),
            "OUTPUT_TRANSFER_FAILED"
        );

        int128 amountIn = int128(-params.amountSpecified);
        // forge-lint: disable-next-line(unsafe-typecast)
        int128 out = int128(int256(currentAmountOut));
        if (params.zeroForOne) {
            _emitSwap(key, -amountIn, out);
            return _packDelta(-amountIn, out);
        }
        _emitSwap(key, out, -amountIn);
        return _packDelta(out, -amountIn);
    }

    function _nextOutput() internal returns (address currentOutputToken, uint256 currentAmountOut) {
        uint256 cursor = swapCursor;
        if (cursor < outputTokenSequence.length) {
            currentOutputToken = outputTokenSequence[cursor];
            currentAmountOut = amountOutSequence[cursor];
        } else {
            currentOutputToken = outputToken;
            currentAmountOut = amountOut;
        }

        swapCursor = cursor + 1;
    }

    function _packDelta(int128 amount0, int128 amount1) internal pure returns (int256) {
        // forge-lint: disable-next-line(unsafe-typecast)
        return (int256(amount0) << 128) | int256(uint256(uint128(amount1)));
    }

    function _poolId(PoolKey calldata key) internal pure returns (bytes32) {
        return keccak256(abi.encode(key.token0, key.token1, key.fee, key.tickSpacing, key.hooks));
    }

    function _emitSwap(PoolKey calldata key, int128 amount0, int128 amount1) internal {
        emit Swap(_poolId(key), msg.sender, amount0, amount1, 0, 0, 0, key.fee);
    }
}
