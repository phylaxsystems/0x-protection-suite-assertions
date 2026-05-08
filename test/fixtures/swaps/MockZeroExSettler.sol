// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC20Like {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

struct MockZeroExSettlerSlippage {
    address payable recipient;
    address buyToken;
    uint256 minAmountOut;
}

/// @notice Small 0x Settler-shaped mock for assertion regression tests.
contract MockZeroExSettler {
    uint256 public transferAmount;
    address public transferSource;

    function setTransferAmount(uint256 amount) external {
        transferAmount = amount;
    }

    function setTransferSource(address source) external {
        transferSource = source;
    }

    function execute(MockZeroExSettlerSlippage calldata slippage, bytes[] calldata, bytes32)
        external
        payable
        returns (bool)
    {
        _settle(slippage);
        return true;
    }

    function executeWithPermit(MockZeroExSettlerSlippage calldata slippage, bytes[] calldata, bytes32, bytes calldata)
        external
        payable
        returns (bool)
    {
        _settle(slippage);
        return true;
    }

    function executeMetaTxn(
        MockZeroExSettlerSlippage calldata slippage,
        bytes[] calldata,
        bytes32,
        address,
        bytes calldata
    ) external returns (bool) {
        _settle(slippage);
        return true;
    }

    function _settle(MockZeroExSettlerSlippage calldata slippage) internal {
        if (slippage.buyToken != address(0)) {
            address source = transferSource;
            if (source == address(0)) {
                IERC20Like(slippage.buyToken).transfer(slippage.recipient, transferAmount);
            } else {
                IERC20Like(slippage.buyToken).transferFrom(source, slippage.recipient, transferAmount);
            }
        }
    }
}
