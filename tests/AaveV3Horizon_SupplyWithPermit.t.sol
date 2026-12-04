// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

import {IERC20} from 'aave-v3-origin/contracts/dependencies/openzeppelin/contracts/IERC20.sol';
import {IERC20Detailed} from 'aave-v3-origin/contracts/dependencies/openzeppelin/contracts/IERC20Detailed.sol';
import {IERC20Permit} from 'aave-helpers/lib/aave-address-book/lib/aave-v3-origin/lib/solidity-utils/lib/openzeppelin-contracts-upgradeable/lib/openzeppelin-contracts/contracts/token/ERC20/extensions/IERC20Permit.sol';
import {IPool} from 'aave-v3-origin/contracts/interfaces/IPool.sol';
import {IAToken} from 'aave-v3-origin/contracts/interfaces/IAToken.sol';
import {WadRayMath} from 'aave-v3-origin/contracts/protocol/libraries/math/WadRayMath.sol';
import {UserConfiguration} from 'aave-v3-origin/contracts/protocol/libraries/configuration/UserConfiguration.sol';
import {ReserveConfiguration} from 'aave-v3-origin/contracts/protocol/libraries/configuration/ReserveConfiguration.sol';
import {DataTypes} from 'aave-v3-origin/contracts/protocol/libraries/types/DataTypes.sol';
import {AaveV3EthereumHorizon, AaveV3EthereumHorizonAssets} from 'aave-address-book-latest/AaveV3EthereumHorizon.sol';
import {AaveV3EthereumHorizonCustom} from 'src/utils/AaveV3EthereumHorizonCustom.sol';
import {ProtocolV3HorizonTestBase} from 'tests/utils/ProtocolV3HorizonTestBase.sol';

/**
 * @dev Fork tests for `supplyWithPermit` on every Horizon reserve whose underlying implements EIP-2612.
 *      The EIP-712 domain of each token is hardcoded, since issuers deviate from `name()` and the
 *      default version. VBILL, ACRED, mGLOBAL and mWIN have no `permit`, and every listed reserve
 *      is checked against that split.
 *      command: FOUNDRY_PROFILE=test forge test --match-contract AaveV3Horizon_SupplyWithPermit_Test -vv
 */
contract AaveV3Horizon_SupplyWithPermit_Test is ProtocolV3HorizonTestBase {
  using WadRayMath for uint256;
  using ReserveConfiguration for DataTypes.ReserveConfigurationMap;

  struct Snapshot {
    uint256 userBalance;
    uint256 aTokenBalance;
    uint256 scaledTotalSupply;
    uint256 nonce;
  }

  bytes32 internal constant EIP712_DOMAIN_TYPEHASH =
    keccak256('EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)');
  bytes32 internal constant PERMIT_TYPEHASH =
    keccak256('Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)');

  IPool internal pool;
  address internal user;
  uint256 internal userPk;

  function setUp() public {
    vm.createSelectFork(vm.rpcUrl('mainnet'), 26460000);

    pool = _pool();
    (user, userPk) = makeAddrAndKey('permitSigner');
    // an EOA, so tokens verify the signature with ecrecover instead of ERC-1271
    assertEq(user.code.length, 0);

    _whitelistRwaPool(pool);
    address[] memory actors = new address[](1);
    actors[0] = user;
    _whitelistRwaUsers(actors);
  }

  function test_supplyWithPermit_USTB() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.USTB_UNDERLYING,
      name: 'Invesco Short Duration US Government Securities Fund',
      version: '1.3.0',
      isRwa: true
    });
  }

  function test_supplyWithPermit_USCC() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.USCC_UNDERLYING,
      name: 'Bitwise Crypto Carry Fund',
      version: '1.3.0',
      isRwa: true
    });
  }

  function test_supplyWithPermit_USYC() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.USYC_UNDERLYING,
      name: 'US Yield Coin',
      version: '2',
      isRwa: true
    });
  }

  function test_supplyWithPermit_JTRSY() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.JTRSY_UNDERLYING,
      name: 'Centrifuge',
      version: '1',
      isRwa: true
    });
  }

  function test_supplyWithPermit_JAAA() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.JAAA_UNDERLYING,
      name: 'Centrifuge',
      version: '1',
      isRwa: true
    });
  }

  function test_supplyWithPermit_HINC() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonCustom.HINC_UNDERLYING,
      name: 'Neuberger Securitize High Income Tokenized Fund',
      version: '1',
      isRwa: true
    });
  }

  function test_supplyWithPermit_USDC() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.USDC_UNDERLYING,
      name: 'USD Coin',
      version: '2',
      isRwa: false
    });
  }

  function test_supplyWithPermit_GHO() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.GHO_UNDERLYING,
      name: 'Gho Token',
      version: '1',
      isRwa: false
    });
  }

  function test_supplyWithPermit_RLUSD() public {
    _testSupplyWithPermit({
      asset: AaveV3EthereumHorizonAssets.RLUSD_UNDERLYING,
      name: 'RLUSD',
      version: '1',
      isRwa: false
    });
  }

  function test_permitSupport_allReserves() public {
    address[] memory reserves = pool.getReservesList();
    for (uint256 i; i < reserves.length; i++) {
      assertEq(
        _supportsPermit(reserves[i]),
        _expectsPermit(reserves[i]),
        IERC20Detailed(reserves[i]).symbol()
      );
    }
  }

  function _testSupplyWithPermit(
    address asset,
    string memory name,
    string memory version,
    bool isRwa
  ) internal {
    bytes32 domainSeparator = _assertDomainSeparator(asset, name, version);

    // removes the supply cap so a reserve over its cap can't revert the supply and mask the permit result
    vm.prank(AaveV3EthereumHorizon.POOL_ADDRESSES_PROVIDER.getACLAdmin());
    AaveV3EthereumHorizon.POOL_CONFIGURATOR.setSupplyCap(asset, 0);

    uint256 amount = 100 * 10 ** IERC20Detailed(asset).decimals();
    if (_needsWhaleDeal(asset)) {
      _dealRwaToken(asset, user, amount);
    } else {
      deal(asset, user, amount);
    }

    IAToken aToken = IAToken(pool.getReserveAToken(asset));
    _assertIsRwa(asset, address(aToken), isRwa);
    Snapshot memory before = _snapshot(asset, aToken);
    uint256 expectedScaledAmount = amount.rayDiv(pool.getReserveNormalizedIncome(asset));

    _supplyWithPermit({
      asset: asset,
      amount: amount,
      domainSeparator: domainSeparator,
      nonce: before.nonce,
      isRwa: isRwa
    });

    assertEq(IERC20Permit(asset).nonces(user), before.nonce + 1);
    assertEq(IERC20(asset).allowance(user, address(pool)), 0);
    assertEq(IERC20(asset).balanceOf(user), before.userBalance - amount);
    assertEq(IERC20(asset).balanceOf(address(aToken)), before.aTokenBalance + amount);
    assertEq(aToken.scaledBalanceOf(user), expectedScaledAmount);
    assertEq(aToken.scaledTotalSupply(), before.scaledTotalSupply + expectedScaledAmount);
    assertEq(
      UserConfiguration.isUsingAsCollateral(
        pool.getUserConfiguration(user),
        pool.getReserveData(asset).id
      ),
      isRwa
    );
    // RWA reserves have borrowing disabled, so their liquidity index stays at 1 ray
    if (isRwa) {
      assertEq(pool.getReserveNormalizedIncome(asset), WadRayMath.RAY);
    }
  }

  function _supplyWithPermit(
    address asset,
    uint256 amount,
    bytes32 domainSeparator,
    uint256 nonce,
    bool isRwa
  ) internal {
    uint256 deadline = vm.getBlockTimestamp() + 1 days;
    (uint8 v, bytes32 r, bytes32 s) = vm.sign(
      userPk,
      _permitDigest({
        domainSeparator: domainSeparator,
        spender: address(pool),
        value: amount,
        nonce: nonce,
        deadline: deadline
      })
    );

    if (isRwa) {
      vm.expectEmit(address(pool));
      emit IPool.ReserveUsedAsCollateralEnabled(asset, user);
    }
    vm.expectEmit(address(pool));
    emit IPool.Supply({
      reserve: asset,
      user: user,
      onBehalfOf: user,
      amount: amount,
      referralCode: 0
    });

    vm.prank(user);
    pool.supplyWithPermit({
      asset: asset,
      amount: amount,
      onBehalfOf: user,
      referralCode: 0,
      deadline: deadline,
      permitV: v,
      permitR: r,
      permitS: s
    });
  }

  /// @dev Reverts for a reserve in neither list, so a new listing has to be classified.
  function _expectsPermit(address asset) internal pure returns (bool) {
    if (
      asset == AaveV3EthereumHorizonAssets.USTB_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.USCC_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.USYC_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.JTRSY_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.JAAA_UNDERLYING ||
      asset == AaveV3EthereumHorizonCustom.HINC_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.USDC_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.GHO_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.RLUSD_UNDERLYING
    ) {
      return true;
    }
    if (
      asset == AaveV3EthereumHorizonAssets.VBILL_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.ACRED_UNDERLYING ||
      asset == AaveV3EthereumHorizonAssets.mGLOBAL_UNDERLYING ||
      asset == AaveV3EthereumHorizonCustom.MWIN_UNDERLYING
    ) {
      return false;
    }
    revert('unclassified reserve');
  }

  /// @dev Signs a permit against the token's own domain separator and checks the allowance it sets.
  function _supportsPermit(address asset) internal returns (bool) {
    (bool hasDomain, bytes memory domain) = asset.staticcall(
      abi.encodeCall(IERC20Permit.DOMAIN_SEPARATOR, ())
    );
    (bool hasNonces, bytes memory nonce) = asset.staticcall(
      abi.encodeCall(IERC20Permit.nonces, (user))
    );
    if (!hasDomain || domain.length != 32 || !hasNonces || nonce.length != 32) {
      return false;
    }

    address spender = makeAddr('permitSpender');
    uint256 value = 1;
    uint256 deadline = vm.getBlockTimestamp() + 1 days;
    (uint8 v, bytes32 r, bytes32 s) = vm.sign(
      userPk,
      _permitDigest({
        domainSeparator: abi.decode(domain, (bytes32)),
        spender: spender,
        value: value,
        nonce: abi.decode(nonce, (uint256)),
        deadline: deadline
      })
    );
    try
      IERC20Permit(asset).permit({
        owner: user,
        spender: spender,
        value: value,
        deadline: deadline,
        v: v,
        r: r,
        s: s
      })
    {} catch {
      return false;
    }
    return IERC20(asset).allowance(user, spender) == value;
  }

  function _permitDigest(
    bytes32 domainSeparator,
    address spender,
    uint256 value,
    uint256 nonce,
    uint256 deadline
  ) internal view returns (bytes32) {
    return
      keccak256(
        abi.encodePacked(
          '\x19\x01',
          domainSeparator,
          keccak256(abi.encode(PERMIT_TYPEHASH, user, spender, value, nonce, deadline))
        )
      );
  }

  /// @dev `isRwa` drives the expected collateral flag and liquidity index, so it must match the reserve.
  function _assertIsRwa(address asset, address aToken, bool isRwa) internal view {
    DataTypes.ReserveConfigurationMap memory config = pool.getConfiguration(asset);
    assertEq(_isRwaAToken(aToken), isRwa, 'rwa aToken');
    assertEq(config.getLtv() != 0, isRwa, 'ltv');
    assertEq(config.getBorrowingEnabled(), !isRwa, 'borrowingEnabled');
  }

  function _assertDomainSeparator(
    address asset,
    string memory name,
    string memory version
  ) internal view returns (bytes32 domainSeparator) {
    domainSeparator = keccak256(
      abi.encode(
        EIP712_DOMAIN_TYPEHASH,
        keccak256(bytes(name)),
        keccak256(bytes(version)),
        block.chainid,
        asset
      )
    );
    assertEq(IERC20Permit(asset).DOMAIN_SEPARATOR(), domainSeparator);
  }

  function _snapshot(address asset, IAToken aToken) internal view returns (Snapshot memory) {
    return
      Snapshot({
        userBalance: IERC20(asset).balanceOf(user),
        aTokenBalance: IERC20(asset).balanceOf(address(aToken)),
        scaledTotalSupply: aToken.scaledTotalSupply(),
        nonce: IERC20Permit(asset).nonces(user)
      });
  }
}
