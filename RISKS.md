# Project Handles Risk Register

This file focuses on the ENS-dependency, setter-selection, and verification-model risks in `JBProjectHandles`. The contract does not hold funds, but bad assumptions here can still mislead frontends, crawlers, and operators.

## How to use this file

- Read `Priority risks` first.
- Use the detailed sections to separate storage behavior from verification behavior.
- Treat `Invariants to Verify` as the minimum proof that a returned handle is either verified or empty.

## Priority risks

| Priority | Risk | Why it matters | Primary controls |
|----------|------|----------------|------------------|
| P1 | ENS dependency and resolver liveness | `handleOf` depends on ENS registry and resolver availability. | Treat handle lookup as soft metadata, not an availability guarantee. |
| P1 | Setter-selection mistakes | Different setters can publish different candidate handles for the same project. | Frontends must choose an explicit trust policy. |
| P2 | Non-normalized labels and stale ENS ownership | The contract stores raw labels and verifies only through the text-record round trip. | ENSIP-15 normalization offchain and periodic resolver rechecks. |

## 1. Trust assumptions

- **ENS Universal Resolver and its owner.** `handleOf` reads through the owner-set ENS Universal Resolver, which resolves ENSv1, ENSv2 and ENSIP-10 wildcard names. The owner can repoint it with `setEnsResolver`; a wrong address can hide every handle or vouch for any text record.
- **Resolver behavior.** `handleOf` trusts the resolver's `text(namehash, "juicebox")` response.
- **Trusted forwarder.** Writes are keyed by `_msgSender()` through `ERC2771Context`. A compromised forwarder can write into another account's setter slot.

## 2. Known risks

- **Permissionless writes.** Anyone can call `setEnsNamePartsFor` for any `(chainId, projectId)`. This is intentional. Verification happens later in `handleOf`.
- **Setter trust is external.** The contract does not know which setter is official.
- **No delete path.** A setter cannot clear its record back to true onchain null state. It can only overwrite with different non-empty labels.
- **ENS label normalization is offchain.** The contract rejects dots, empty labels, control characters, and `"eth"` as a name part, but it does not normalize case or Unicode.
- **ENS failures resolve to empty after resolver lookup.** `handleOf` treats the owner-set ENS Universal Resolver as trusted. It returns `""` when it has no code (e.g. on chains without ENS), when the name has no resolver or a label is longer than 255 bytes, or when the `resolve` call reverts (including CCIP-read `OffchainLookup`) or returns malformed ABI data. The read is also bounded so a name-owner-controlled resolver cannot grief readers: the call forwards only a 300,000-gas stipend and copies at most 256 text-record bytes from the response, far above the expected `chainId:projectId` value. An overlong or expensive resolver response therefore soft-fails to `""` instead of forcing unbounded onchain copies or running the read out of gas. A malicious or broken ENS resolver can hide an otherwise stored handle, but it cannot forge verification or corrupt another setter's record.
- **Cross-chain semantics are social, not enforced.** `chainId` is only part of the lookup key and expected text-record value.

## 3. Integration risks

- **Ownership changes do not migrate setter slots.** If a project changes owners, the old owner's entry remains stored.
- **Bots must not treat stored parts as verified output.** `ensNamePartsOf(...)` returns what a setter stored. `handleOf(...)` is the verification surface.
- **Read-only metadata can still be availability-sensitive.** A UI that blocks on `handleOf` can degrade when ENS or the resolver is unavailable.

## 4. Invariants to verify

- `setEnsNamePartsFor` only writes to `_ensNamePartsOf[chainId][projectId][_msgSender()]`.
- Empty arrays, empty labels, labels containing `.`, labels containing control characters, and the label `"eth"` always revert.
- `handleOf` returns `""` when no stored parts exist, no resolver exists, the resolver text call reverts, exceeds its gas stipend, or returns malformed/oversized ABI data, or the `juicebox` text record does not equal `"{chainId}:{projectId}"`.
- `_formatHandle` and `_namehash` preserve the intended label ordering.

## 5. Accepted behaviors

### 5.1 Multiple competing setters are allowed

The contract intentionally allows many setters to publish candidate ENS handles for the same `(chainId, projectId)`. The consuming client must decide whose setter slot to trust.

### 5.2 Unverified records stay stored but resolve to empty

If a setter stores labels that never get the correct ENS text record, or if the ENS name later expires or changes hands, the labels remain onchain but `handleOf` returns `""`. This separation between storage and verification is intentional.
