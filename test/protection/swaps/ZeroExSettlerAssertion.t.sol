// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";

import {CredibleTest} from "../../../src/CredibleTest.sol";
import {ZeroExSettlerAssertion} from "../../../src/protection/swaps/examples/ZeroExSettlerAssertion.sol";

import {ERC20Mock} from "../../fixtures/swaps/ERC20Mock.sol";
import {MockZeroExSettler, MockZeroExSettlerSlippage} from "../../fixtures/swaps/MockZeroExSettler.sol";
import {MockZeroExSettlerRegistry} from "../../fixtures/swaps/MockZeroExSettlerRegistry.sol";

/// @title ZeroExSettlerAssertionTest
/// @notice cl.assertion-armed regression tests for 0x Settler router assertions.
/// @dev Covers registry freshness, recipient minimum-credit, and pre-approved transfer-source
///      checks against small Settler-shaped mocks.
contract ZeroExSettlerAssertionTest is Test, CredibleTest {
    uint128 internal constant TAKER_SUBMITTED_FEATURE = 2;

    ERC20Mock internal token;
    MockZeroExSettler internal settler;
    MockZeroExSettlerRegistry internal registry;
    address internal recipient = makeAddr("recipient");
    address internal source = makeAddr("source");

    function setUp() public {
        token = new ERC20Mock();
        settler = new MockZeroExSettler();
        registry = new MockZeroExSettlerRegistry();
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, address(settler));
        token.mint(address(settler), 1_000 ether);
    }

    function _arm(bytes4 fnSelector) internal {
        bytes memory createData = abi.encodePacked(
            type(ZeroExSettlerAssertion).creationCode,
            abi.encode(address(settler), address(registry), TAKER_SUBMITTED_FEATURE)
        );
        cl.assertion(address(settler), createData, fnSelector);
    }

    function _slippage(uint256 minAmountOut) internal view returns (MockZeroExSettlerSlippage memory) {
        return MockZeroExSettlerSlippage({
            recipient: payable(recipient), buyToken: address(token), minAmountOut: minAmountOut
        });
    }

    /// @notice Current registry Settler passes the liveness/freshness assertion.
    function testCurrentRegistrySettlerPasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Previous registry Settler passes to support 0x API dwell-time routing.
    function testPreviousRegistrySettlerPasses() public {
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, makeAddr("newSettler"));
        registry.setPrev(TAKER_SUBMITTED_FEATURE, address(settler));
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice An unregistered Settler trips the registry freshness assertion.
    function testUnregisteredSettlerTrips() public {
        registry.setOwnerOf(TAKER_SUBMITTED_FEATURE, makeAddr("newSettler"));
        registry.setPrev(TAKER_SUBMITTED_FEATURE, makeAddr("oldSettler"));
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertSettlerRegistered.selector);
        vm.expectRevert(bytes("0xSettler: unregistered settler"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Recipient balance delta at least equal to signed minimum passes.
    function testRecipientMinimumCreditPasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertRecipientReceivesMinimumBuyAmount.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice A successful call that credits less than `minAmountOut` trips the assertion.
    function testRecipientMinimumCreditTrips() public {
        settler.setTransferAmount(99 ether);

        _arm(ZeroExSettlerAssertion.assertRecipientReceivesMinimumBuyAmount.selector);
        vm.expectRevert(bytes("0xSettler: recipient credited below minimum"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Settler-funded transfers pass when the transfer source has no pre-call approval.
    function testNoPreApprovedTransferSourcePasses() public {
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertNoPreApprovedTransferSource.selector);
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }

    /// @notice Transfers from an account that pre-approved the Settler trip the allowance assertion.
    function testPreApprovedTransferSourceTrips() public {
        token.mint(source, 100 ether);
        vm.prank(source);
        token.approve(address(settler), 100 ether);
        settler.setTransferSource(source);
        settler.setTransferAmount(100 ether);

        _arm(ZeroExSettlerAssertion.assertNoPreApprovedTransferSource.selector);
        vm.expectRevert(bytes("0xSettler: transfer source pre-approved settler"));
        settler.execute(_slippage(100 ether), new bytes[](0), bytes32(0));
    }
}
