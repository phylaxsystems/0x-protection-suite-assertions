# 0x Protection Suite Assertions

Credible Layer example assertions and tests for 0x Settler protections.

## Contents

- 0x Settler registry freshness checks for current and previous Settler deployments.
- ERC20 recipient minimum-credit checks against the signed `minAmountOut`.
- Pre-approved transfer source protection for allowance-drain paths.
- Minimal 0x Settler-shaped mocks and focused `CredibleTest` regression tests.

## Assertions

The main assertion bundle is `src/protection/swaps/examples/ZeroExSettlerAssertion.sol`.

It registers V2 `registerFnCallTrigger` hooks for supported Settler entry points and uses call-scoped fork reads so each invariant is evaluated against the exact accepted execution.

## Test

```sh
pcl test
```

The tests use `CredibleTest` and should be run with `pcl test` rather than `forge test` alone.
