// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IZeroExUniV4PoolManagerLike} from "./ZeroExSettlerInterfaces.sol";

struct ZeroExSettlerV2Action {
    address sellToken;
    address pool;
    bool zeroForOne;
}

struct ZeroExSettlerV2Snapshot {
    address token0;
    address token1;
    uint256 reserve0;
    uint256 reserve1;
}

struct ZeroExSettlerV3Action {
    uint256 bps;
    bytes path;
}

struct ZeroExSettlerV3Hop {
    address inputToken;
    address outputToken;
    uint8 forkId;
    uint24 poolId;
}

struct ZeroExSettlerV4FirstFill {
    IZeroExUniV4PoolManagerLike.PoolKey key;
    address sellToken;
    address buyToken;
    bool zeroForOne;
}

/// @notice Pure calldata and packed-path decoding helpers for mainnet 0x Settler swap introspection.
library ZeroExSettlerMainnetSwapIntrospectionCodec {
    address internal constant ETH_SENTINEL = 0xEeeeeEeeeEeEeeEeEeEeeEEEeeeeEeeeeeeeEEeE;
    uint256 internal constant UNI_V3_SINGLE_HOP_PATH_SIZE = 64;
    uint256 internal constant UNI_V3_PATH_SKIP_HOP_SIZE = 44;

    bytes4 internal constant UNISWAPV2_ACTION =
        bytes4(keccak256("UNISWAPV2(address,address,uint256,address,uint24,uint256)"));
    bytes4 internal constant UNISWAPV3_ACTION = bytes4(keccak256("UNISWAPV3(address,uint256,bytes,uint256)"));
    bytes4 internal constant UNISWAPV4_ACTION =
        bytes4(keccak256("UNISWAPV4(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));

    bytes4 internal constant RFQ_ACTION =
        bytes4(keccak256("RFQ(address,(address,uint256,uint256,uint256),address,bytes,address,uint256)"));
    bytes4 internal constant BASIC_ACTION = bytes4(keccak256("BASIC(address,uint256,address,uint256,bytes)"));
    bytes4 internal constant POSITIVE_SLIPPAGE_ACTION =
        bytes4(keccak256("POSITIVE_SLIPPAGE(address,address,uint256,uint256)"));
    bytes4 internal constant BALANCERV3_ACTION =
        bytes4(keccak256("BALANCERV3(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));
    bytes4 internal constant EKUBO_ACTION =
        bytes4(keccak256("EKUBO(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));
    bytes4 internal constant EKUBOV3_ACTION =
        bytes4(keccak256("EKUBOV3(address,address,uint256,bool,uint256,uint256,bytes,uint256)"));
    bytes4 internal constant EULERSWAP_ACTION =
        bytes4(keccak256("EULERSWAP(address,address,uint256,address,bool,uint256)"));
    bytes4 internal constant MAVERICKV2_ACTION =
        bytes4(keccak256("MAVERICKV2(address,address,uint256,address,bool,int32,uint256)"));
    bytes4 internal constant BEBOP_ACTION = bytes4(
        keccak256(
            "BEBOP(address,address,(uint256,address,uint256,address,uint256,uint256,uint256),(bytes,uint256),uint256)"
        )
    );
    bytes4 internal constant DODOV1_ACTION = bytes4(keccak256("DODOV1(address,uint256,address,bool,uint256)"));
    bytes4 internal constant DODOV2_ACTION = bytes4(keccak256("DODOV2(address,address,uint256,address,bool,uint256)"));
    bytes4 internal constant MAKERPSM_ACTION =
        bytes4(keccak256("MAKERPSM(address,uint256,bool,uint256,address,address)"));

    function actionsFromCallInput(bytes memory input) internal pure returns (bytes[] memory actions) {
        require(input.length >= 164, "0xSettler: short calldata");

        uint256 actionsOffset = readWord(input, 100);
        uint256 arrayHead = 4 + actionsOffset;
        require(arrayHead + 32 <= input.length, "0xSettler: malformed actions");

        uint256 length = readWord(input, arrayHead);
        actions = new bytes[](length);

        for (uint256 i; i < length; ++i) {
            uint256 elementOffset = readWord(input, arrayHead + 32 + i * 32);
            uint256 elementHead = arrayHead + 32 + elementOffset;
            require(elementHead + 32 <= input.length, "0xSettler: malformed action");

            uint256 elementLength = readWord(input, elementHead);
            uint256 dataStart = elementHead + 32;
            require(dataStart + elementLength <= input.length, "0xSettler: truncated action");

            bytes memory action = new bytes(elementLength);
            for (uint256 j; j < elementLength; ++j) {
                action[j] = input[dataStart + j];
            }
            actions[i] = action;
        }
    }

    function selectorOf(bytes memory data) internal pure returns (bytes4 selector) {
        require(data.length >= 4, "0xSettler: short action");
        selector = bytes4(
            uint32(uint8(data[0])) << 24 | uint32(uint8(data[1])) << 16 | uint32(uint8(data[2])) << 8
                | uint32(uint8(data[3]))
        );
    }

    function isUniV2Action(bytes4 selector) internal pure returns (bool) {
        return selector == UNISWAPV2_ACTION;
    }

    function isUniV3Action(bytes4 selector) internal pure returns (bool) {
        return selector == UNISWAPV3_ACTION;
    }

    function isUniV4Action(bytes4 selector) internal pure returns (bool) {
        return selector == UNISWAPV4_ACTION;
    }

    function isKnownSkippedMainnetAction(bytes4 selector) internal pure returns (bool) {
        return selector == RFQ_ACTION || selector == BASIC_ACTION || selector == POSITIVE_SLIPPAGE_ACTION
            || selector == BALANCERV3_ACTION || selector == EKUBO_ACTION || selector == EKUBOV3_ACTION
            || selector == EULERSWAP_ACTION || selector == MAVERICKV2_ACTION || selector == BEBOP_ACTION
            || selector == DODOV1_ACTION || selector == DODOV2_ACTION || selector == MAKERPSM_ACTION;
    }

    function decodeUniV2Action(bytes memory action) internal pure returns (ZeroExSettlerV2Action memory decoded) {
        address recipient;
        uint256 bps;
        uint256 amountOutMin;
        uint24 swapInfo;
        (recipient, decoded.sellToken, bps, decoded.pool, swapInfo, amountOutMin) =
            abi.decode(tail(action), (address, address, uint256, address, uint24, uint256));
        recipient;
        bps;
        amountOutMin;
        decoded.zeroForOne = (swapInfo & 1) == 1;
    }

    function decodeUniV3Action(bytes memory action) internal pure returns (ZeroExSettlerV3Action memory decoded) {
        address recipient;
        uint256 minAmountOut;
        (recipient, decoded.bps, decoded.path, minAmountOut) =
            abi.decode(tail(action), (address, uint256, bytes, uint256));
        recipient;
        minAmountOut;
    }

    function decodeV3Hop(bytes memory path, uint256 offset) internal pure returns (ZeroExSettlerV3Hop memory hop) {
        hop.inputToken = readAddress(path, offset);
        hop.forkId = uint8(path[offset + 20]);
        hop.poolId = uint24(uint8(path[offset + 21])) << 16 | uint24(uint8(path[offset + 22])) << 8
            | uint24(uint8(path[offset + 23]));
        hop.outputToken = readAddress(path, offset + 44);
    }

    function hasV3Hop(bytes memory path, uint256 offset) internal pure returns (bool) {
        return path.length >= offset + UNI_V3_SINGLE_HOP_PATH_SIZE;
    }

    function nextV3HopOffset(uint256 offset) internal pure returns (uint256) {
        return offset + UNI_V3_PATH_SKIP_HOP_SIZE;
    }

    function decodeUniV4FirstFill(bytes memory action) internal pure returns (ZeroExSettlerV4FirstFill memory decoded) {
        address actionSellToken;
        uint256 bps;
        bytes memory fills;
        (, actionSellToken, bps,,,, fills,) =
            abi.decode(tail(action), (address, address, uint256, bool, uint256, uint256, bytes, uint256));
        if (bps == 0) {
            return decoded;
        }
        require(fills.length >= 52, "0xSettler: short UniV4 fills");

        decoded.sellToken = actionSellToken;

        uint8 packingKey = uint8(fills[22]);
        uint256 cursor = 23;
        if (packingKey == 1) {
            decoded.buyToken = readAddress(fills, cursor);
            cursor += 20;
        } else if (packingKey == 3) {
            decoded.sellToken = readAddress(fills, cursor);
            decoded.buyToken = readAddress(fills, cursor + 20);
            cursor += 40;
        } else {
            revert("0xSettler: unsupported UniV4 fill");
        }

        uint24 fee = readUint24(fills, cursor);
        cursor += 3;
        int24 tickSpacing = int24(readUint24(fills, cursor));
        cursor += 3;
        address hooks = readAddress(fills, cursor);

        decoded.zeroForOne = decoded.sellToken == ETH_SENTINEL
            || (decoded.buyToken != ETH_SENTINEL && decoded.sellToken < decoded.buyToken);
        decoded.key = IZeroExUniV4PoolManagerLike.PoolKey({
            token0: decoded.zeroForOne ? v4Currency(decoded.sellToken) : v4Currency(decoded.buyToken),
            token1: decoded.zeroForOne ? v4Currency(decoded.buyToken) : v4Currency(decoded.sellToken),
            fee: fee,
            tickSpacing: tickSpacing,
            hooks: hooks
        });
    }

    function tail(bytes memory data) internal pure returns (bytes memory result) {
        require(data.length >= 4, "0xSettler: short data");
        result = new bytes(data.length - 4);
        for (uint256 i; i < result.length; ++i) {
            result[i] = data[i + 4];
        }
    }

    function readWord(bytes memory data, uint256 offset) internal pure returns (uint256 word) {
        for (uint256 i; i < 32; ++i) {
            word = (word << 8) | uint8(data[offset + i]);
        }
    }

    function readAddress(bytes memory data, uint256 offset) internal pure returns (address value) {
        require(data.length >= offset + 20, "0xSettler: short packed address");
        uint160 raw;
        for (uint256 i; i < 20; ++i) {
            raw = (raw << 8) | uint160(uint8(data[offset + i]));
        }
        value = address(raw);
    }

    function readUint24(bytes memory data, uint256 offset) internal pure returns (uint24 value) {
        require(data.length >= offset + 3, "0xSettler: short packed uint24");
        value =
            uint24(uint8(data[offset])) << 16 | uint24(uint8(data[offset + 1])) << 8 | uint24(uint8(data[offset + 2]));
    }

    function v4Currency(address token) internal pure returns (address) {
        return token == ETH_SENTINEL ? address(0) : token;
    }
}
