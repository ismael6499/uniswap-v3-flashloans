# AMM V3 Flash Loans Integration

![Solidity](https://img.shields.io/badge/Solidity-0.8.26-363636?style=flat-square&logo=solidity)
![Foundry](https://img.shields.io/badge/Foundry-Testing-FF9E0F?style=flat-square)
![Coverage](https://img.shields.io/badge/Coverage-100%25-brightgreen?style=flat-square)

A smart contract integration executing non-reentrant single-token and dual-token flash loans on Uniswap V3. This project demonstrates callback verification and exact repayment calculation directly through Uniswap V3 pools using Solidity 0.8.26.

---

## 🏗 Architecture & Technical Deep Dive

This integration interfaces directly with Uniswap V3 Pools (deployed on Ethereum mainnet) utilizing the `IUniswapV3FlashCallback` standard.

### 1. Flash Loan Mechanics
- **Context:** Flash loans allow borrowing arbitrary asset amounts from a pool without collateral, provided the borrowed principal plus the pool fee is repaid in the same execution transaction.
- **Implementation:** 
  - **Initiation:** The contract calls `IUniswapV3Pool(pool).flash` specifying the recipient, target borrow amounts (`amount0` and `amount1`), and a data payload.
  - **Execution:** The pool transfers the requested assets to the recipient and triggers the `uniswapV3FlashCallback` callback on the contract.

### 2. Callback Caller Verification
- **Context:** Anyone can call the contract's public `uniswapV3FlashCallback` entrypoint directly. Without validation checks, malicious actors could invoke the callback and trick the contract into transferring arbitrary tokens to mock pools, draining contract assets.
- **Implementation:** The callback contract recomputes the expected pool address dynamically using the factory registry:
  ```solidity
  IUniswapV3Pool pool = IUniswapV3Pool(msg.sender);
  address expectedPool = FACTORY.getPool(pool.token0(), pool.token1(), pool.fee());
  if (msg.sender != expectedPool) {
      revert UnauthorizedCallback();
  }
  ```
  This guarantees that only legitimate pools can execute callback logic.

### 3. Precise Repayment Logic
- **Context:** Simple flash loan contracts transfer their entire token balances back to the pool to complete repayment. This is highly insecure and inefficient, as any extra tokens or trading profits accumulated during execution would be lost to the pool as overpayments.
- **Implementation:** The contract decodes the original borrow amounts from the callback data payload:
  ```solidity
  (address caller, uint256 amount0, uint256 amount1) = abi.decode(data, (address, uint256, uint256));
  ```
  It then calculates the exact repayment required (`principal + fee`) and transfers only that amount, protecting execution profits:
  ```solidity
  uint256 repayAmount0 = amount0 + fee0;
  uint256 repayAmount1 = amount1 + fee1;
  ```

### 4. Reentrancy Lock Alignment
- **Context:** The `flash` entrypoint is exposed to public execution and requires reentrancy locks to prevent reentrant loop vulnerabilities. However, applying reentrancy locks to both the entrypoint and callback causes execution failures because the pool makes a nested call back into the contract.
- **Implementation:** The contract applies the `nonReentrant` lock from a custom `ReentrancyGuard` to the `flash` entrypoint. The `uniswapV3FlashCallback` remains unlocked by reentrancy locks but is fully secured via the factory pool verification check.

---

## 🧪 Testing & Quality Assurance

The test suite is built on **Foundry**, executing fork tests directly against Ethereum mainnet. It achieves **100.00% Line and Branch Coverage** for the flash loan contract.

### Test Suite Highlights
- **Single and Dual Borrowing:** Validates successful flash borrowing and repayment of a single asset (USDC) and dual assets (USDC and WETH) simultaneously.
- **Callback Authentication Mocking:** Deploys a mock `FakePool` contract to verify that unauthorized callers attempting to invoke the callback are correctly reverted with `UnauthorizedCallback()`.
- **Exception Assertions:** Asserts correct reverts under zero borrow amounts or invalid pool configurations.

### Executing the Test Suite

Configure the RPC endpoint and run the tests:
```bash
forge test --fork-url https://ethereum-rpc.publicnode.com -vvv
```

---

## 📊 Coverage Report

```text
╭--------------------------------+------------------+------------------+----------------+----------------╮
| File                           | % Lines          | % Statements     | % Branches     | % Funcs        |
+================================+==================+==================+================+================+
| src/UniswapV3Flash.sol         | 100.00% (23/23)  | 100.00% (24/24)  | 100.00% (10/10)| 100.00% (3/3)  |
| src/utils/ReentrancyGuard.sol  | 100.00% (6/6)    | 100.00% (6/6)    | 100.00% (2/2)  | 100.00% (2/2)  |
|--------------------------------+------------------+------------------+----------------+----------------|
| Total                          | 100.00% (29/29)  | 100.00% (30/30)  | 100.00% (12/12)| 100.00% (5/5)  |
╰--------------------------------+------------------+------------------+----------------+----------------╯
```
