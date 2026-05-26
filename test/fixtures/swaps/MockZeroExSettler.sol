// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20Like {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

interface IMockUniV2PairLike {
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IMockUniV3PoolLike {
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);
}

interface IMockUniV4PoolManagerLike {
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

    function swap(PoolKey calldata key, SwapParams calldata params, bytes calldata hookData)
        external
        returns (int256 balanceDelta);
}

struct MockZeroExSettlerSlippage {
    address payable recipient;
    address buyToken;
    uint256 minAmountOut;
}

struct MockTokenPermissions {
    address token;
    uint256 amount;
}

struct MockPermitTransferFrom {
    MockTokenPermissions permitted;
    uint256 nonce;
    uint256 deadline;
}

/// @notice Small 0x Settler-shaped mock for assertion regression tests.
contract MockZeroExSettler {
    uint256 internal constant UNI_V3_SINGLE_HOP_PATH_SIZE = 64;
    address internal constant UNI_V3_FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    bytes32 internal constant UNI_V3_INIT_HASH = 0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;
    address internal constant MAINNET_UNI_V4_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;

    bytes4 internal constant UNISWAPV2_ACTION =
        bytes4(keccak256("UNISWAPV2(address,address,uint256,address,uint24,uint256)"));
    bytes4 internal constant UNISWAPV3_ACTION = bytes4(keccak256("UNISWAPV3(address,uint256,bytes,uint256)"));
    bytes4 internal constant UNISWAPV4_ACTION =
        bytes4(keccak256("UNISWAPV4(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));
    bytes4 internal constant UNISWAPV3_VIP_ACTION =
        bytes4(keccak256("UNISWAPV3_VIP(address,((address,uint256),uint256,uint256),bytes,bytes,uint256)"));
    bytes4 internal constant METATXN_UNISWAPV3_VIP_ACTION =
        bytes4(keccak256("METATXN_UNISWAPV3_VIP(address,((address,uint256),uint256,uint256),bytes,uint256)"));
    bytes4 internal constant UNISWAPV4_VIP_ACTION = bytes4(
        keccak256("UNISWAPV4_VIP(address,((address,uint256),uint256,uint256),bool,uint256,uint256,bytes,bytes,uint256)")
    );
    bytes4 internal constant METATXN_UNISWAPV4_VIP_ACTION = bytes4(
        keccak256(
            "METATXN_UNISWAPV4_VIP(address,((address,uint256),uint256,uint256),bool,uint256,uint256,bytes,uint256)"
        )
    );

    uint256 public transferAmount;
    address public transferSource;
    uint256 public swapSellAmount;
    uint256 public swapBuyAmount;
    uint256[] internal swapSellAmountSequence;
    uint256[] internal swapBuyAmountSequence;
    uint256 internal swapExecutionCursor;

    function setTransferAmount(uint256 amount) external {
        transferAmount = amount;
    }

    function setTransferSource(address source) external {
        transferSource = source;
    }

    function setSwapAmounts(uint256 sellAmount, uint256 buyAmount) external {
        swapSellAmount = sellAmount;
        swapBuyAmount = buyAmount;
        delete swapSellAmountSequence;
        delete swapBuyAmountSequence;
        swapExecutionCursor = 0;
    }

    function setSwapAmountSequence(uint256[] calldata sellAmounts, uint256[] calldata buyAmounts) external {
        require(sellAmounts.length == buyAmounts.length, "BAD_SWAP_SEQUENCE");

        delete swapSellAmountSequence;
        delete swapBuyAmountSequence;
        for (uint256 i; i < sellAmounts.length; ++i) {
            swapSellAmountSequence.push(sellAmounts[i]);
            swapBuyAmountSequence.push(buyAmounts[i]);
        }
        swapExecutionCursor = 0;
    }

    function execute(MockZeroExSettlerSlippage calldata slippage, bytes[] calldata actions, bytes32)
        external
        payable
        returns (bool)
    {
        _dispatchActions(actions);
        _settle(slippage);
        return true;
    }

    function executeWithPermit(
        MockZeroExSettlerSlippage calldata slippage,
        bytes[] calldata actions,
        bytes32,
        bytes calldata
    ) external payable returns (bool) {
        _dispatchActions(actions);
        _settle(slippage);
        return true;
    }

    function executeMetaTxn(
        MockZeroExSettlerSlippage calldata slippage,
        bytes[] calldata actions,
        bytes32,
        address,
        bytes calldata
    ) external returns (bool) {
        _dispatchActions(actions);
        _settle(slippage);
        return true;
    }

    function _dispatchActions(bytes[] calldata actions) internal {
        for (uint256 i; i < actions.length; ++i) {
            bytes calldata action = actions[i];
            if (action.length < 4) {
                continue;
            }

            bytes4 selector = bytes4(action[:4]);
            if (selector == UNISWAPV2_ACTION) {
                (, address sellToken, uint256 bps, address pool, uint24 swapInfo,) =
                    abi.decode(action[4:], (address, address, uint256, address, uint24, uint256));
                if (bps != 0) {
                    (uint256 sellAmount, uint256 buyAmount) = _nextSwapAmounts();
                    bool zeroForOne = (swapInfo & 1) == 1;
                    require(IERC20Like(sellToken).transfer(pool, sellAmount), "SELL_TRANSFER_FAILED");
                    IMockUniV2PairLike(pool)
                        .swap(zeroForOne ? 0 : buyAmount, zeroForOne ? buyAmount : 0, address(this), "");
                }
            } else if (selector == UNISWAPV3_ACTION) {
                (, uint256 bps, bytes memory path,) = abi.decode(action[4:], (address, uint256, bytes, uint256));
                _dispatchUniV3Path(path, bps != 0);
            } else if (selector == UNISWAPV3_VIP_ACTION) {
                (, MockPermitTransferFrom memory permit, bytes memory path,,) =
                    abi.decode(action[4:], (address, MockPermitTransferFrom, bytes, bytes, uint256));
                _dispatchUniV3Path(path, permit.permitted.amount != 0);
            } else if (selector == METATXN_UNISWAPV3_VIP_ACTION) {
                (, MockPermitTransferFrom memory permit, bytes memory path,) =
                    abi.decode(action[4:], (address, MockPermitTransferFrom, bytes, uint256));
                _dispatchUniV3Path(path, permit.permitted.amount != 0);
            } else if (selector == UNISWAPV4_ACTION) {
                (, address sellToken, uint256 bps,,,, bytes memory fills,) =
                    abi.decode(action[4:], (address, address, uint256, bool, uint256, uint256, bytes, uint256));
                _dispatchUniV4Fills(sellToken, fills, bps != 0);
            } else if (selector == UNISWAPV4_VIP_ACTION) {
                (, MockPermitTransferFrom memory permit,,,, bytes memory fills,,) = abi.decode(
                    action[4:], (address, MockPermitTransferFrom, bool, uint256, uint256, bytes, bytes, uint256)
                );
                _dispatchUniV4Fills(permit.permitted.token, fills, permit.permitted.amount != 0);
            } else if (selector == METATXN_UNISWAPV4_VIP_ACTION) {
                (, MockPermitTransferFrom memory permit,,,, bytes memory fills,) =
                    abi.decode(action[4:], (address, MockPermitTransferFrom, bool, uint256, uint256, bytes, uint256));
                _dispatchUniV4Fills(permit.permitted.token, fills, permit.permitted.amount != 0);
            }
        }
    }

    function _dispatchUniV3Path(bytes memory path, bool shouldSwap) internal {
        if (!shouldSwap || path.length < UNI_V3_SINGLE_HOP_PATH_SIZE) {
            return;
        }

        (uint256 sellAmount,) = _nextSwapAmounts();
        (address inputToken, uint8 forkId, uint24 poolId, uint160 sqrtPriceLimitX96, address outputToken) =
            _decodeFirstV3Hop(path);
        forkId;
        address token0 = inputToken < outputToken ? inputToken : outputToken;
        address token1 = inputToken < outputToken ? outputToken : inputToken;
        address pool = _deriveUniV3Pool(token0, token1, poolId);
        bool zeroForOne = inputToken < outputToken;
        require(IERC20Like(inputToken).transfer(pool, sellAmount), "V3_SELL_TRANSFER_FAILED");
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 amountSpecified = int256(sellAmount);
        IMockUniV3PoolLike(pool).swap(address(this), zeroForOne, amountSpecified, sqrtPriceLimitX96, "");
    }

    function _dispatchUniV4Fills(address sellToken, bytes memory fills, bool shouldSwap) internal {
        if (!shouldSwap) {
            return;
        }

        address currentSellToken = sellToken;
        address currentBuyToken;
        uint256 cursor;
        while (cursor < fills.length) {
            uint16 fillBps;
            IMockUniV4PoolManagerLike.PoolKey memory key;
            IMockUniV4PoolManagerLike.SwapParams memory params;
            (fillBps, currentSellToken, currentBuyToken, key, params, cursor) =
                _decodeNextV4Fill(currentSellToken, currentBuyToken, fills, cursor);
            if (fillBps == 0) {
                continue;
            }

            (uint256 sellAmount,) = _nextSwapAmounts();
            // forge-lint: disable-next-line(unsafe-typecast)
            params.amountSpecified = -int256(sellAmount);
            require(
                IERC20Like(currentSellToken).transfer(MAINNET_UNI_V4_POOL_MANAGER, sellAmount),
                "V4_SELL_TRANSFER_FAILED"
            );
            IMockUniV4PoolManagerLike(MAINNET_UNI_V4_POOL_MANAGER).swap(key, params, "");
        }
    }

    function _nextSwapAmounts() internal returns (uint256 sellAmount, uint256 buyAmount) {
        uint256 cursor = swapExecutionCursor;
        if (cursor < swapSellAmountSequence.length) {
            sellAmount = swapSellAmountSequence[cursor];
            buyAmount = swapBuyAmountSequence[cursor];
        } else {
            sellAmount = swapSellAmount;
            buyAmount = swapBuyAmount;
        }

        swapExecutionCursor = cursor + 1;
    }

    function _settle(MockZeroExSettlerSlippage calldata slippage) internal {
        if (slippage.buyToken != address(0)) {
            address source = transferSource;
            if (source == address(0)) {
                require(IERC20Like(slippage.buyToken).transfer(slippage.recipient, transferAmount), "TRANSFER_FAILED");
            } else {
                require(
                    IERC20Like(slippage.buyToken).transferFrom(source, slippage.recipient, transferAmount),
                    "TRANSFER_FROM_FAILED"
                );
            }
        }
    }

    function _decodeFirstV3Hop(bytes memory path)
        internal
        pure
        returns (address inputToken, uint8 forkId, uint24 poolId, uint160 sqrtPriceLimitX96, address outputToken)
    {
        inputToken = _readAddress(path, 0);
        forkId = uint8(path[20]);
        poolId = uint24(uint8(path[21])) << 16 | uint24(uint8(path[22])) << 8 | uint24(uint8(path[23]));
        sqrtPriceLimitX96 = uint160(_readAddress(path, 24));
        outputToken = _readAddress(path, 44);
    }

    function _deriveUniV3Pool(address token0, address token1, uint24 poolId) internal pure returns (address) {
        bytes32 salt =
            poolId == 0 ? keccak256(abi.encode(token0, token1)) : keccak256(abi.encode(token0, token1, poolId));
        return address(uint160(uint256(keccak256(abi.encodePacked(hex"ff", UNI_V3_FACTORY, salt, UNI_V3_INIT_HASH)))));
    }

    function _decodeNextV4Fill(
        address previousSellToken,
        address previousBuyToken,
        bytes memory fills,
        uint256 fillOffset
    )
        internal
        pure
        returns (
            uint16 fillBps,
            address sellToken,
            address buyToken,
            IMockUniV4PoolManagerLike.PoolKey memory key,
            IMockUniV4PoolManagerLike.SwapParams memory params,
            uint256 nextFillOffset
        )
    {
        fillBps = uint16(uint8(fills[fillOffset])) << 8 | uint16(uint8(fills[fillOffset + 1]));
        uint160 sqrtPriceLimitX96 = uint160(_readAddress(fills, fillOffset + 2));
        uint8 packingKey = uint8(fills[fillOffset + 22]);
        uint256 cursor = fillOffset + 23;
        if (packingKey == 0) {
            sellToken = previousSellToken;
            buyToken = previousBuyToken;
        } else if (packingKey == 1) {
            sellToken = previousSellToken;
            buyToken = _readAddress(fills, cursor);
            cursor += 20;
        } else if (packingKey == 2) {
            sellToken = previousBuyToken;
            buyToken = _readAddress(fills, cursor);
            cursor += 20;
        } else if (packingKey == 3) {
            sellToken = _readAddress(fills, cursor);
            buyToken = _readAddress(fills, cursor + 20);
            cursor += 40;
        } else {
            revert("BAD_V4_PACKING_KEY");
        }

        uint24 fee = _readUint24(fills, cursor);
        cursor += 3;
        int24 tickSpacing = int24(_readUint24(fills, cursor));
        cursor += 3;
        address hooks = _readAddress(fills, cursor);
        cursor += 20;
        uint256 hookDataLength = _readUint24(fills, cursor);
        cursor += 3;
        nextFillOffset = cursor + hookDataLength;

        bool zeroForOne = sellToken < buyToken;
        key = IMockUniV4PoolManagerLike.PoolKey({
            token0: zeroForOne ? sellToken : buyToken,
            token1: zeroForOne ? buyToken : sellToken,
            fee: fee,
            tickSpacing: tickSpacing,
            hooks: hooks
        });
        params = IMockUniV4PoolManagerLike.SwapParams({
            zeroForOne: zeroForOne, amountSpecified: 0, sqrtPriceLimitX96: sqrtPriceLimitX96
        });
    }

    function _readAddress(bytes memory data, uint256 offset) internal pure returns (address value) {
        uint160 raw;
        for (uint256 i; i < 20; ++i) {
            raw = (raw << 8) | uint160(uint8(data[offset + i]));
        }
        value = address(raw);
    }

    function _readUint24(bytes memory data, uint256 offset) internal pure returns (uint24 value) {
        value =
            uint24(uint8(data[offset])) << 16 | uint24(uint8(data[offset + 1])) << 8 | uint24(uint8(data[offset + 2]));
    }
}
