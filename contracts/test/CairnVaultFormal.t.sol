// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {CairnVault} from "../src/CairnVault.sol";
import {MockUSDC} from "./mocks/Mocks.sol";

/// @notice Minimal HEVM cheatcode interface compatible with Halmos 0.3.x symbolic execution.
interface IHevm {
    function assume(bool) external pure;
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
}

/// @notice Dedicated deployer helper keeping CairnVaultFormalTest initcode below 24KB so Foundry
///         emits standard CREATE instead of `vm.deployCode` cheatcode.
contract CairnVaultFormalDeployer {
    function deployVault(
        IERC20 usdc,
        address admin,
        address guardian,
        address allocator,
        address treasury
    ) external returns (CairnVault) {
        return new CairnVault(
            usdc,
            "Cairn USDC",
            "crnUSDC",
            admin,
            guardian,
            allocator,
            treasury,
            address(0),
            800,
            type(uint128).max
        );
    }
}

/// @title CairnVaultFormalTest
/// @notice Halmos symbolic formal verification suite (`check_*`) mathematically proving core
///         solvency, HWM fee idempotency/caps, and non-custodial invariants over ALL symbolic inputs.
contract CairnVaultFormalTest {
    IHevm internal constant hevm = IHevm(address(uint160(uint256(keccak256("hevm cheat code")))));

    MockUSDC internal usdc;
    CairnVault internal vault;

    address internal admin = address(0x1001);
    address internal guardian = address(0x1002);
    address internal allocator = address(0x1003);
    address internal treasury = address(0x1004);
    address internal user = address(0x2001);

    function setUp() public {
        usdc = new MockUSDC();
        CairnVaultFormalDeployer deployer = new CairnVaultFormalDeployer();
        vault = deployer.deployVault(IERC20(address(usdc)), admin, guardian, allocator, treasury);
    }

    /// @notice FORMAL PROOF 1: For ALL symbolic deposit amounts in [1 USDC, 1B USDC],
    ///         immediate deposit -> redeem NEVER prints free assets and preserves user principal within <=1 wei.
    function check_DepositRedeemNoArbitrageAndPrincipalSafe(uint256 amount) public {
        hevm.assume(amount >= 1e6 && amount <= 1_000_000_000e6);

        usdc.mint(user, amount);
        hevm.startPrank(user);
        usdc.approve(address(vault), amount);
        uint256 shares = vault.deposit(amount, user);
        uint256 returnedAssets = vault.redeem(shares, user, user);
        hevm.stopPrank();

        assert(returnedAssets <= amount);
        assert(amount - returnedAssets <= 1);
    }

    /// @notice FORMAL PROOF 2: For ALL symbolic deposits & yields, HWM performance fee accrual is
    ///         strictly idempotent (2nd call mints 0) and fee value never exceeds 8% of genuine yield (+2 wei).
    function check_HwmFeeBoundedAndIdempotent(uint256 depositAmt, uint256 yieldAmt) public {
        hevm.assume(depositAmt >= 1_000e6 && depositAmt <= 10_000_000e6);
        hevm.assume(yieldAmt >= 10e6 && yieldAmt <= depositAmt);

        usdc.mint(user, depositAmt);
        hevm.startPrank(user);
        usdc.approve(address(vault), depositAmt);
        vault.deposit(depositAmt, user);
        hevm.stopPrank();

        usdc.mint(address(vault), yieldAmt);

        uint256 feeShares1 = vault.accruePerformanceFee();
        uint256 feeShares2 = vault.accruePerformanceFee();

        assert(feeShares2 == 0);

        uint256 feeValue = vault.convertToAssets(feeShares1);
        uint256 maxFee = (yieldAmt * 800) / 10_000 + 2;
        assert(feeValue <= maxFee);
    }

    /// @notice FORMAL PROOF 3: Setting performance fee > 1500 bps ALWAYS reverts for ALL uint16 > 1500.
    function check_PerformanceFeeHardCapImmutable(uint16 requestedFee) public {
        hevm.assume(requestedFee > 1_500);
        hevm.prank(admin);
        (bool ok, ) = address(vault).call(
            abi.encodeCall(vault.setPerformanceFeeBps, (requestedFee))
        );
        assert(!ok);
    }

    /// @notice FORMAL PROOF 4: Admin can NEVER extract underlying USDC via rescueStrayToken for ANY deposit/recipient.
    function check_AdminCannotExtractUnderlyingPrincipal(uint256 depositAmt, address recipient) public {
        hevm.assume(depositAmt >= 1e6 && depositAmt <= 10_000_000e6);
        hevm.assume(recipient != address(0));

        usdc.mint(user, depositAmt);
        hevm.startPrank(user);
        usdc.approve(address(vault), depositAmt);
        vault.deposit(depositAmt, user);
        hevm.stopPrank();

        hevm.prank(admin);
        (bool ok, ) = address(vault).call(
            abi.encodeCall(vault.rescueStrayToken, (address(usdc), recipient))
        );
        assert(!ok);
        assert(vault.totalAssets() == depositAmt);
    }
}
