# Administration

## At a glance

| Item | Details |
| --- | --- |
| Scope | Permissionless project-handle publication keyed by caller identity |
| Control posture | Permissionless writes; one owner power: which ENS Universal Resolver `handleOf` reads through |
| Highest-risk actions | Offchain clients trusting the wrong setter or stale handle-resolution policy; the owner pointing reads at a wrong resolver |
| Recovery posture | Fix the client trust model; the owner can repoint the ENS Universal Resolver when ENS ships a new one |

## Purpose

`nana-project-handles-v6` has one privileged function, `setEnsResolver`, so handle reads can follow ENS when it deploys a new Universal Resolver (as ENSv2 did on mainnet in October 2026, which left migrated names without a resolver in the ENSv1 registry). Apart from that, the real control question is how clients choose which `setter` address they trust when resolving a handle.

## Control model

- An `Ownable` owner, set at deploy to the deployment Safe, with one power: `setEnsResolver`
- No governance
- No pause
- No upgrade
- Immutable ERC-2771 forwarder configuration

## Roles

| Role | How Assigned | Scope | Notes |
| --- | --- | --- | --- |
| Owner | Constructor, `Ownable` transfer | Global | Can repoint the ENS Universal Resolver |
| Anyone | No assignment | Global | Can set ENS name parts for themselves as setter |
| Client integrator | Offchain choice | Per UI or indexer | Decides which setter to treat as authoritative |

## Privileged surfaces

| Function | Who | Effect |
| --- | --- | --- |
| `setEnsResolver(resolver)` | Owner | Changes the ENS Universal Resolver every `handleOf` read goes through. A wrong or empty address makes handles read as unverified or, if malicious, lets it vouch for any text record. It cannot touch stored name parts. |

Relevant permissionless functions are:

- `setEnsNamePartsFor(...)`
- `handleOf(...)`

## Immutable and one-way

- There is no admin delete path.
- The trusted forwarder is constructor-immutable.
- Records are keyed by `_msgSender()`, so changing the trust model requires new code, not an admin action.

## Operational notes

- Frontends should choose the trusted setter explicitly, usually the current project owner.
- Treat stale records as a client-resolution problem, not an onchain admin problem.

## Machine notes

- Do not confuse stored handle data with canonical project ownership; the contract does not verify that relationship.
- Treat client-side setter selection as the real trust decision.
- If an indexer resolves handles from the wrong setter, fix the indexer instead of looking for onchain admin recovery.

## Recovery

- If ENS replaces its Universal Resolver, the owner calls `setEnsResolver` with the new address.
- If a client trusted the wrong setter, fix the client or indexer logic.

## Admin boundaries

- Nobody can curate, delete, or seize records. The owner only chooses where text records are read from.
- Nobody can verify project ownership onchain through this repo; clients decide which setter matters.

## Source map

- `src/JBProjectHandles.sol`
- `src/interfaces/IJBProjectHandles.sol`
- `script/Deploy.s.sol`
- `script/helpers/ProjectHandlesDeploymentLib.sol`
- `test/JBProjectHandles.t.sol`
