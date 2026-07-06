// SPDX-License-Identifier: MIT
pragma solidity ^0.8.27;

import {Script, console} from "forge-std/Script.sol";
import {euint64, externalEuint64} from "@fhevm/solidity/lib/FHE.sol";
import {FheType} from "@fhevm/host-contracts/contracts/shared/FheType.sol";
import {InputProofHelper} from "forge-fhevm/InputProofHelper.sol";
import {ConfidentialToken} from "../src/ConfidentialToken.sol";

interface IACL {
    function delegateForUserDecryption(
        address delegate,
        address contractAddress,
        uint64 expirationDate
    ) external;

    function isHandleDelegatedForUserDecryption(
        address delegator,
        address delegate,
        address contractAddress,
        bytes32 handle
    ) external view returns (bool);
}

/// @notice Demo commands against a local Anvil node carrying the forge-fhevm host stack
/// (start `anvil`, run `../forge-fhevm/deploy-local.sh` once, then):
///
///   RPC="--rpc-url http://127.0.0.1:8545 --broadcast"
///   forge script script/Demo.s.sol $RPC                                # full scenario
///   forge script script/Demo.s.sol --sig "deploy()" $RPC
///   forge script script/Demo.s.sol --sig "delegate()" $RPC
///   forge script script/Demo.s.sol --sig "mint(uint64)" 1000 $RPC
///   forge script script/Demo.s.sol --sig "transfer(uint64)" 400 $RPC
///
/// The token is deployed via CREATE2 with a fixed salt, so its address is deterministic and
/// every command recomputes it — no address needs to be passed around.
contract Demo is Script {
    string constant NAME = "Demo Confidential Token";
    string constant SYMBOL = "dCFT";
    string constant URI = "https://example.com/demo";
    bytes32 constant SALT = bytes32(0);

    // Anvil default dev accounts: #0 owner, #1 holder, #2 recipient, #3 indexer.
    uint256 constant OWNER_PK =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;
    uint256 constant HOLDER_PK =
        0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d;
    address constant RECIPIENT = 0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC;
    address constant INDEXER = 0x90F79bf6EB2c4f870365E785982E1f101E93b906;

    // forge-fhevm deploy-local.sh dev defaults: the local ACL, the gateway-side EIP-712 domain
    // the InputVerifier is initialized with, and the coprocessor signer key we use to sign
    // input proofs ourselves — standing in for the off-chain relayer of a real network.
    address constant ACL = 0x50157CFfD6bBFA2DECe204a89ec419c23ef5755D;
    address constant GATEWAY_INPUT_VERIFICATION =
        0x812b06e1CDCE800494b79fFE4f925A504a9A9810;
    uint256 constant GATEWAY_CHAIN_ID = 10901;
    uint256 constant COPROCESSOR_SIGNER_PK =
        0x7ec8ada6642fc4ccfb7729bc29c17cf8d21b61abd5642d1db992c0b8672ab901;

    uint8 nonce;

    /// @notice Full scenario: deploy -> delegate -> mint 1000 -> transfer 400 -> verify the
    /// indexer (and nobody else) holds delegated decryption rights on the holder's balance.
    function run() external {
        deploy();
        delegate();
        mint(1000);
        transfer(400);

        address holder = vm.addr(HOLDER_PK);
        bytes32 balance = euint64.unwrap(
            token().confidentialBalanceOf(holder)
        );
        console.log(
            "indexer may decrypt holder balance (expect true):",
            IACL(ACL).isHandleDelegatedForUserDecryption(
                holder,
                INDEXER,
                address(token()),
                balance
            )
        );
        console.log(
            "recipient may decrypt it (expect false):",
            IACL(ACL).isHandleDelegatedForUserDecryption(
                holder,
                RECIPIENT,
                address(token()),
                balance
            )
        );
    }

    /// @notice 1) Owner deploys the token
    function deploy() public {
        if (address(token()).code.length > 0) {
            console.log(
                "ConfidentialToken (already deployed):",
                address(token())
            );
            return;
        }
        require(
            ACL.code.length > 0,
            "FHEVM host stack missing; run ../forge-fhevm/deploy-local.sh first"
        );
        vm.startBroadcast(OWNER_PK);
        new ConfidentialToken{salt: SALT}(NAME, SYMBOL, URI, vm.addr(OWNER_PK));
        vm.stopBroadcast();
        console.log("ConfidentialToken:", address(token()));
    }

    /// @notice 2) Holder delegates user-decryption rights on the token to the indexer via the
    /// ACL — this emits DelegatedForUserDecryption, the event the confidential-indexer ingests.
    function delegate() public {
        vm.startBroadcast(HOLDER_PK);
        IACL(ACL).delegateForUserDecryption(
            INDEXER,
            address(token()),
            uint64(block.timestamp + 365 days)
        );
        vm.stopBroadcast();
        console.log("delegated to indexer until:", block.timestamp + 365 days);
    }

    /// @notice 3) Owner mints an encrypted amount to the holder.
    function mint(uint64 amount) public {
        (externalEuint64 encrypted, bytes memory proof) = encryptInput(
            amount,
            vm.addr(OWNER_PK)
        );
        vm.startBroadcast(OWNER_PK);
        token().mint(vm.addr(HOLDER_PK), encrypted, proof);
        vm.stopBroadcast();
    }

    /// @notice 4) Holder transfers an encrypted amount to the recipient.
    function transfer(uint64 amount) public {
        (externalEuint64 encrypted, bytes memory proof) = encryptInput(
            amount,
            vm.addr(HOLDER_PK)
        );
        vm.startBroadcast(HOLDER_PK);
        token().confidentialTransfer(RECIPIENT, encrypted, proof);
        vm.stopBroadcast();
    }

    /// @dev The deterministic CREATE2 address (via forge's canonical CREATE2 factory).
    function token() internal pure returns (ConfidentialToken) {
        bytes memory initCode = abi.encodePacked(
            type(ConfidentialToken).creationCode,
            abi.encode(NAME, SYMBOL, URI, vm.addr(OWNER_PK))
        );
        return
            ConfidentialToken(vm.computeCreate2Address(SALT, keccak256(initCode)));
    }

    /// @dev Builds a real encrypted input + coprocessor-signed input proof, exactly what the Zama
    /// Relayer SDK produces off-chain. The cleartext is carried as proof extraData so the local
    /// cleartext executor can track the value (signed over, ignored by handle derivation).
    function encryptInput(
        uint64 value,
        address user
    ) internal returns (externalEuint64, bytes memory) {
        bytes32[] memory handles = new bytes32[](1);
        handles[0] = InputProofHelper.computeInputHandle(
            abi.encodePacked(
                keccak256(abi.encode(value, user, block.timestamp, ++nonce))
            ),
            0,
            FheType.Uint64,
            ACL,
            uint64(block.chainid)
        );

        bytes memory extraData = abi.encode(uint256(value));
        bytes32 digest = InputProofHelper.computeInputVerificationDigest(
            handles,
            user,
            address(token()),
            block.chainid,
            extraData,
            InputProofHelper.computeInputVerifierDomainSeparator(
                GATEWAY_INPUT_VERIFICATION,
                GATEWAY_CHAIN_ID
            )
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(
            COPROCESSOR_SIGNER_PK,
            digest
        );

        bytes[] memory signatures = new bytes[](1);
        signatures[0] = abi.encodePacked(r, s, v);
        return (
            externalEuint64.wrap(handles[0]),
            InputProofHelper.assembleInputProof(handles, signatures, extraData)
        );
    }
}
