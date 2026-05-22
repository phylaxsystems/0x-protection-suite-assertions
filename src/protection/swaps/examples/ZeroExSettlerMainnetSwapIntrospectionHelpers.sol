// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {PhEvm} from "../../../PhEvm.sol";

import {
    ZeroExSettlerMainnetSwapIntrospectionCodec,
    ZeroExSettlerV2Action,
    ZeroExSettlerV2Snapshot,
    ZeroExSettlerV3Action,
    ZeroExSettlerV3Hop,
    ZeroExSettlerV4FirstFill
} from "./ZeroExSettlerMainnetSwapIntrospectionCodec.sol";
import {IZeroExUniV2PoolLike, IZeroExUniV3PoolLike, IZeroExUniV4PoolManagerLike} from "./ZeroExSettlerInterfaces.sol";
import {ZeroExSettlerHelpers} from "./ZeroExSettlerHelpers.sol";

/// @title ZeroExSettlerMainnetSwapIntrospectionHelpers
/// @author Phylax Systems
/// @notice Mainnet 0x Settler action decoding and venue-specific swap checks.
abstract contract ZeroExSettlerMainnetSwapIntrospectionHelpers is ZeroExSettlerHelpers {
    using ZeroExSettlerMainnetSwapIntrospectionCodec for bytes;

    uint256 internal constant BASIS = 10_000;
    uint256 internal constant Q96 = 2 ** 96;
    uint256 internal constant MAX_ACTIONS = 32;
    bytes32 internal constant UNI_V4_POOLS_SLOT = bytes32(uint256(6));

    address internal constant UNI_V3_FACTORY = 0x1F98431c8aD98523631AE4a59f267346ea31F984;
    address internal constant PANCAKE_V3_FACTORY = 0x41ff9AA7e16B8B1a8a8dc4f0eFacd93D02d071c9;
    address internal constant SUSHI_V3_MAINNET_FACTORY = 0xbACEB8eC6b9355Dfc0269C18bac9d6E2Bdc29C4F;
    address internal constant MAINNET_UNI_V4_POOL_MANAGER = 0x000000000004444c5dc75cB358380D2e3dE08A90;

    bytes32 internal constant UNI_V3_INIT_HASH = 0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;
    bytes32 internal constant PANCAKE_V3_INIT_HASH = 0x6ce8eb472fa82df5469c6ab6d485f17c3ad13c8cd7af59b3d4a8026c5ce0f7e2;

    bytes4 internal constant V2_SWAP_SELECTOR = IZeroExUniV2PoolLike.swap.selector;
    bytes4 internal constant V3_SWAP_SELECTOR = IZeroExUniV3PoolLike.swap.selector;
    bytes4 internal constant V4_SWAP_SELECTOR = IZeroExUniV4PoolManagerLike.swap.selector;
    bytes4 internal constant V4_EXTSLOAD_SELECTOR = IZeroExUniV4PoolManagerLike.extsload.selector;

    uint8 internal constant UNI_V3_FORK_ID = 0;
    uint8 internal constant PANCAKE_V3_FORK_ID = 1;
    uint8 internal constant SUSHI_V3_FORK_ID = 2;

    uint256 internal immutable MAX_PRICE_IMPACT_BPS;

    constructor(address settler_, address registry_, uint128 featureId_, uint256 maxPriceImpactBps_)
        ZeroExSettlerHelpers(settler_, registry_, featureId_)
    {
        require(maxPriceImpactBps_ < BASIS, "0xSettler: invalid price impact bps");
        MAX_PRICE_IMPACT_BPS = maxPriceImpactBps_;
    }

    function _assertMainnetActionsWithinPriceImpact(uint256 callStart, uint256 callEnd) internal view {
        bytes[] memory actions = ph.callinputAt(callStart).actionsFromCallInput();
        require(actions.length <= MAX_ACTIONS, "0xSettler: too many actions");

        for (uint256 i; i < actions.length; ++i) {
            bytes4 selector = actions[i].selectorOf();
            if (ZeroExSettlerMainnetSwapIntrospectionCodec.isUniV2Action(selector)) {
                _assertUniV2Action(actions[i], callStart, callEnd);
            } else if (ZeroExSettlerMainnetSwapIntrospectionCodec.isUniV3Action(selector)) {
                _assertUniV3Action(actions[i], callStart, callEnd);
            } else if (ZeroExSettlerMainnetSwapIntrospectionCodec.isUniV4Action(selector)) {
                _assertUniV4Action(actions[i], callStart, callEnd);
            } else if (ZeroExSettlerMainnetSwapIntrospectionCodec.isKnownSkippedMainnetAction(selector)) {
                continue;
            }
        }
    }

    function _assertUniV2Action(bytes memory action, uint256 callStart, uint256 callEnd) internal view {
        callEnd;
        ZeroExSettlerV2Action memory decoded = action.decodeUniV2Action();
        ZeroExSettlerV2Snapshot memory snapshot = _readV2Snapshot(decoded.pool, _preCall(callStart));
        PhEvm.Log[] memory logs = _erc20LogsForCall(callStart);

        address outputToken = decoded.zeroForOne ? snapshot.token1 : snapshot.token0;
        uint256 inputAmount = _transferValue(logs, decoded.sellToken, address(0), decoded.pool);
        uint256 outputAmount = _transferValue(logs, outputToken, decoded.pool, address(0));
        require(inputAmount != 0 && outputAmount != 0, "0xSettler: empty UniV2 swap outcome");
        _requireRatioWithinImpact(
            outputAmount,
            inputAmount,
            decoded.zeroForOne ? snapshot.reserve1 : snapshot.reserve0,
            decoded.zeroForOne ? snapshot.reserve0 : snapshot.reserve1
        );
    }

    function _readV2Snapshot(address pool, PhEvm.ForkId memory fork)
        internal
        view
        returns (ZeroExSettlerV2Snapshot memory snapshot)
    {
        (uint112 reserve0, uint112 reserve1,) = abi.decode(
            _viewAt(pool, abi.encodeCall(IZeroExUniV2PoolLike.getReserves, ()), fork), (uint112, uint112, uint32)
        );
        snapshot.token0 = _readAddressAt(pool, abi.encodeCall(IZeroExUniV2PoolLike.token0, ()), fork);
        snapshot.token1 = _readAddressAt(pool, abi.encodeCall(IZeroExUniV2PoolLike.token1, ()), fork);
        snapshot.reserve0 = reserve0;
        snapshot.reserve1 = reserve1;
    }

    function _assertUniV3Action(bytes memory action, uint256 callStart, uint256 callEnd) internal view {
        callEnd;
        ZeroExSettlerV3Action memory decoded = action.decodeUniV3Action();
        if (decoded.bps == 0) {
            return;
        }

        PhEvm.Log[] memory logs = _erc20LogsForCall(callStart);
        uint256 offset;
        while (ZeroExSettlerMainnetSwapIntrospectionCodec.hasV3Hop(decoded.path, offset)) {
            _assertUniV3Hop(decoded.path.decodeV3Hop(offset), logs, callStart);
            offset = ZeroExSettlerMainnetSwapIntrospectionCodec.nextV3HopOffset(offset);
        }
    }

    function _assertUniV3Hop(ZeroExSettlerV3Hop memory hop, PhEvm.Log[] memory logs, uint256 callStart) internal view {
        (address token0, address token1, bool zeroForOne) = hop.inputToken < hop.outputToken
            ? (hop.inputToken, hop.outputToken, true)
            : (hop.outputToken, hop.inputToken, false);

        address pool = _deriveV3Pool(hop.forkId, token0, token1, hop.poolId);
        IZeroExUniV3PoolLike poolLike = IZeroExUniV3PoolLike(pool);
        (uint160 sqrtPriceX96,,,,,,) = abi.decode(
            _viewAt(pool, abi.encodeCall(poolLike.slot0, ()), _preCall(callStart)),
            (uint160, int24, uint16, uint16, uint16, uint8, bool)
        );

        _requireV3LikePriceWithinImpact(
            _transferValue(logs, hop.outputToken, pool, address(0)),
            _transferValue(logs, hop.inputToken, address(0), pool),
            sqrtPriceX96,
            zeroForOne
        );
    }

    function _assertUniV4Action(bytes memory action, uint256 callStart, uint256 callEnd) internal view {
        callEnd;
        ZeroExSettlerV4FirstFill memory fill = action.decodeUniV4FirstFill();
        if (fill.key.token0 == address(0) || fill.key.token1 == address(0)) {
            return;
        }

        PhEvm.Log[] memory logs = _erc20LogsForCall(callStart);
        uint256 inputAmount = _transferValue(logs, fill.sellToken, address(0), MAINNET_UNI_V4_POOL_MANAGER);
        uint256 outputAmount = _transferValue(logs, fill.buyToken, MAINNET_UNI_V4_POOL_MANAGER, address(0));
        uint160 sqrtPriceX96 = _readV4SqrtPriceX96(fill.key, _preCall(callStart));
        _requireV3LikePriceWithinImpact(outputAmount, inputAmount, sqrtPriceX96, fill.zeroForOne);
    }

    function _requireV3LikePriceWithinImpact(
        uint256 outputAmount,
        uint256 inputAmount,
        uint160 sqrtPriceX96,
        bool zeroForOne
    ) internal view {
        require(inputAmount != 0 && outputAmount != 0, "0xSettler: empty swap outcome");

        uint256 priceX96 = ph.mulDivDown(uint256(sqrtPriceX96), uint256(sqrtPriceX96), Q96);
        if (priceX96 == 0) {
            return;
        }

        if (zeroForOne) {
            _requireRatioWithinImpact(outputAmount, inputAmount, priceX96, Q96);
        } else {
            _requireRatioWithinImpact(outputAmount, inputAmount, Q96, priceX96);
        }
    }

    function _requireRatioWithinImpact(uint256 amountOut, uint256 amountIn, uint256 referenceOut, uint256 referenceIn)
        internal
        view
    {
        if (referenceOut == 0 || referenceIn == 0) {
            return;
        }

        require(
            ph.ratioGe(amountOut, amountIn, referenceOut, referenceIn, MAX_PRICE_IMPACT_BPS),
            "0xSettler: intermediate price impact too high"
        );
    }

    function _readV4SqrtPriceX96(IZeroExUniV4PoolManagerLike.PoolKey memory key, PhEvm.ForkId memory fork)
        internal
        view
        returns (uint160 sqrtPriceX96)
    {
        bytes32 poolId = keccak256(abi.encode(key.token0, key.token1, key.fee, key.tickSpacing, key.hooks));
        bytes32 slot0Slot = keccak256(abi.encode(poolId, UNI_V4_POOLS_SLOT));
        bytes32 raw = abi.decode(
            _viewAt(MAINNET_UNI_V4_POOL_MANAGER, abi.encodeWithSelector(V4_EXTSLOAD_SELECTOR, slot0Slot), fork),
            (bytes32)
        );
        sqrtPriceX96 = uint160(uint256(raw));
    }

    function _deriveV3Pool(uint8 forkId, address token0, address token1, uint24 poolId)
        internal
        pure
        returns (address pool)
    {
        (address factory, bytes32 initHash) = _v3ForkInfo(forkId);
        bytes32 salt =
            poolId == 0 ? keccak256(abi.encode(token0, token1)) : keccak256(abi.encode(token0, token1, poolId));
        pool = address(uint160(uint256(keccak256(abi.encodePacked(hex"ff", factory, salt, initHash)))));
    }

    function _v3ForkInfo(uint8 forkId) internal pure returns (address factory, bytes32 initHash) {
        if (forkId == UNI_V3_FORK_ID) {
            return (UNI_V3_FACTORY, UNI_V3_INIT_HASH);
        }
        if (forkId == PANCAKE_V3_FORK_ID) {
            return (PANCAKE_V3_FACTORY, PANCAKE_V3_INIT_HASH);
        }
        if (forkId == SUSHI_V3_FORK_ID) {
            return (SUSHI_V3_MAINNET_FACTORY, UNI_V3_INIT_HASH);
        }
        revert("0xSettler: unsupported UniV3 fork");
    }

    function _erc20LogsForCall(uint256 callId) internal view returns (PhEvm.Log[] memory logs) {
        PhEvm.LogQuery memory query = PhEvm.LogQuery({emitter: address(0), signature: ERC20_TRANSFER_SIG});
        return ph.getLogsForCall(query, callId);
    }

    function _transferValue(PhEvm.Log[] memory logs, address token, address from, address to)
        internal
        pure
        returns (uint256 value)
    {
        for (uint256 i; i < logs.length; ++i) {
            if (!_isErc20Transfer(logs[i]) || logs[i].emitter != token) {
                continue;
            }

            if (
                (from == address(0) || _topicAddress(logs[i].topics[1]) == from)
                    && (to == address(0) || _topicAddress(logs[i].topics[2]) == to)
            ) {
                value += abi.decode(logs[i].data, (uint256));
            }
        }
    }
}
