// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

// forge-lint: disable-next-line(unaliased-plain-import)
import "forge-std/Test.sol";

import {ENS} from "@ensdomains/ens-contracts/contracts/registry/ENS.sol";
import {IExtendedResolver} from "@ensdomains/ens-contracts/contracts/resolvers/profiles/IExtendedResolver.sol";
import {ITextResolver} from "@ensdomains/ens-contracts/contracts/resolvers/profiles/ITextResolver.sol";
import {IUniversalResolver} from "@ensdomains/ens-contracts/contracts/universalResolver/IUniversalResolver.sol";

import {JBProjectHandles} from "../../src/JBProjectHandles.sol";

/// @notice Live-ENS fork tests against the ENSv2 Universal Resolver, after ENSv2 activated on mainnet. Only the leaf
/// resolver's `text` answer is mocked (no real name carries a `juicebox` record); the Universal Resolver, the ENSv2
/// registries and the ENSv1 fallback all run as deployed.
contract ENSMainnetFork is Test {
    ENS internal constant ENS_V1_REGISTRY = ENS(0x00000000000C2E074eC69A0dFb2997BA6C7d2e1e);
    IUniversalResolver internal constant UNIVERSAL_RESOLVER =
        IUniversalResolver(0xeEeEEEeE14D718C2B47D9923Deab1335E144EeEe);

    JBProjectHandles internal handles;

    function setUp() public {
        vm.createSelectFork("ethereum", 26_610_000);
        handles =
            new JBProjectHandles({trustedForwarder: address(0), owner: address(this), resolver: UNIVERSAL_RESOLVER});
    }

    /// @notice A name migrated to ENSv2 has no resolver in the ENSv1 registry, which is why reading through the
    /// registry broke. Through the Universal Resolver it verifies.
    function testFork_handleOf_migratedEnsV2Name_verifies() public {
        bytes32 node = _setPartsAndNode("nick");
        assertEq(ENS_V1_REGISTRY.resolver(node), address(0), "nick.eth should be ENSv2-only at this block");

        // ENSv2 resolvers answer through ENSIP-10 `resolve(name, data)`.
        vm.mockCall({
            callee: 0xF4f1007EA430848F2fAd60e405A54Fc100fEc341,
            data: abi.encodeCall(
                IExtendedResolver.resolve,
                (abi.encodePacked(uint8(4), "nick", uint8(3), "eth", uint8(0)), _textCall(node))
            ),
            returnData: abi.encode(abi.encode("1:1"))
        });
        assertEq(handles.handleOf(1, 1, address(this)), "nick");
    }

    /// @notice A name still on ENSv1 keeps verifying through the Universal Resolver's ENSv1 fallback.
    function testFork_handleOf_ensV1Name_verifies() public {
        bytes32 node = _setPartsAndNode("jbx");
        address resolver = ENS_V1_REGISTRY.resolver(node);
        assertTrue(resolver != address(0), "jbx.eth should still have an ENSv1 resolver");

        _mockText({resolver: resolver, node: node, record: "1:1"});
        assertEq(handles.handleOf(1, 1, address(this)), "jbx");
    }

    /// @notice A multi-label name exercises the DNS encoding of every label against the live Universal Resolver.
    function testFork_handleOf_subname_verifies() public {
        string[] memory parts = new string[](2);
        parts[0] = "ens";
        parts[1] = "app";
        handles.setEnsNamePartsFor(1, 1, parts);

        bytes32 node = keccak256(
            abi.encodePacked(
                keccak256(
                    abi.encodePacked(keccak256(abi.encodePacked(bytes32(0), keccak256("eth"))), keccak256("ens"))
                ),
                keccak256("app")
            )
        );
        address resolver = ENS_V1_REGISTRY.resolver(node);
        assertTrue(resolver != address(0), "app.ens.eth should have an ENSv1 resolver");

        _mockText({resolver: resolver, node: node, record: "1:1"});
        assertEq(handles.handleOf(1, 1, address(this)), "app.ens");
    }

    /// @notice A real name without a matching `juicebox` record reads as unverified.
    function testFork_handleOf_realNameWithoutRecord_returnsEmpty() public {
        _setPartsAndNode("juicebox");
        assertEq(handles.handleOf(1, 1, address(this)), "");
    }

    /// @notice A name that does not exist soft-fails to empty when the Universal Resolver reverts.
    function testFork_handleOf_unregisteredName_returnsEmpty() public {
        string[] memory parts = new string[](2);
        parts[0] = "juicebox-handle-test";
        parts[1] = "definitely-not-registered-test";
        handles.setEnsNamePartsFor(1, 1, parts);

        assertEq(handles.handleOf(1, 1, address(this)), "");
    }

    function _setPartsAndNode(string memory label) internal returns (bytes32 node) {
        string[] memory parts = new string[](1);
        parts[0] = label;
        handles.setEnsNamePartsFor(1, 1, parts);
        node = keccak256(
            abi.encodePacked(keccak256(abi.encodePacked(bytes32(0), keccak256("eth"))), keccak256(bytes(label)))
        );
    }

    function _mockText(address resolver, bytes32 node, string memory record) internal {
        vm.mockCall({callee: resolver, data: _textCall(node), returnData: abi.encode(record)});
    }

    function _textCall(bytes32 node) internal pure returns (bytes memory) {
        return abi.encodeCall(ITextResolver.text, (node, "juicebox"));
    }
}
