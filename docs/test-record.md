# Test record — reference v0.3.5 (2026-11-29)

## Toolchain

| Tool | Version |
|---|---|
| forge | 1.5.1-stable (b0a9dd9) |
| solc | 0.8.24+commit.e11b9ed9, IR pipeline, optimizer runs = 1 |
| forge-std | v1.17.0 (f3dae6e) |
| node / ethers | v22.22.0 / 6.13.4 (`tools/vectors.js`) |
| eipw-lint-js | 0.11.0 with `ethereum/ERCs` `config/eipw.toml` |
| python | 3 (`scripts/make-filing-package.py`, JCS cross-check, schema validation with `jsonschema`) |

## Results

`forge test`: **112 passed, 0 failed, 0 skipped** across 10 suites; solc warnings: none.

| Suite | Tests | Covers |
|---|---|---|
| `SAISpec` | 17 | every validation rule of ERC Section 3.2 and Section 8: role and phase bounds, duplicate and zero roles, authority shape and length (16), activation authority, advance authority and the `RECRUIT` admitter rule, conclusion path, fallbacks required, member bounds, duration cap, initiator role module, objective validation, parent state, phase 0 `RECRUIT`, unknown and registered vocabulary terms, `specHash`, ERC-165 |
| `SAILifecycle` | 16 | activation under `ROSTER_MET`, `AUTHORITY`, `BOTH`; abort by authority or after the window; suspend and resume; `enforceRoster` with permissionless resume once the roster holds; two-stage inactivity; hard deadline (also while suspended); conclude by acceptance authority and by authority; `CONCLUDING` allows only `leave`; dissolve by authority or after the settlement window; succession carrying members as candidates, rejecting bad shapes and refusing a member listed twice; revision counter and `Changed` |
| `SAIMembership` | 25 | admit-then-accept and apply-then-admit; seat uniqueness; open-phase self-join; gated refusal; caps and unknown roles; eligibility at admission; challenge with true, false and reverting modules; a gas-starved module that catches its own reads (a sweep of gas limits never suspends the honest member; without the remainder rule it does from about 1.0M gas); reinstatement on evidence through `challenge`; `expel` re-evaluating the module (reinstates on true, reverts `SAI_Unevaluable` when unevaluable, exits on false); expulsion after grace and reinstatement on judgment; removal of candidates versus members; `leave` always; `joinBySig` by an EOA and by an ERC-1271 wallet, expired and wrong-charter rejection, replay after exit and after a phase change; substitution in a closed phase; a module whose evidence falls due on a schedule fixed at deployment, written to Section 6.4 (`challenge` unevaluable inside a dispute window and before a dispute ends; an answer when each ends — the undisputed result stands, the unresolved dispute fails; late evidence, a resubmission after a rejection and appeal rounds funded by anyone, each with an end of its own, answer `false` rather than revert, so `expel` acts on them; a dispute opened at the last moment of its window that still runs its full length and ends by the evidence's final deadline; a failed piece of evidence that stands while the next is pending, where a member whose last evidence stood is protected up to the next final deadline; evidence accepted late or on appeal after its final deadline reinstates) |
| `SAIPhases` | 7 | `INHERIT`, `RECRUIT` and `SELECT` advances with lazy exits and counter resets; role maxima and eligibility on `SELECT`; a `SELECT` advance refused when it would carry a member into the initiator role; input window closing admissions and contributions; last phase; role authority following the ledger |
| `SAICharter` | 10 | minor versus material amendments (exit window, completion hold); a changed commitment or objective hash made material by construction and the one-way `material` flag (with the `CharterAmended` event); nobody authorized of any kind after dissolution; the account's recovery path (set only by a representative before dissolution, `recover` only after, zero means nothing leaves); milestones gating `ACHIEVED`; contribution modes; `setCharterURI` and authority transfer; account binding once; resources with a verifying adapter and detachment |
| `SAIDecision` | 9 | the decision adapter against the vendored ERC-8436 registries: `open` checks, Yes admits through the real registry (subject and obligation carry the phase), No records refusal, `NoDecision` is the status quo, removal by council, a material amendment invalidating a pending proposal, a proposal approved in phase 0 refused after an advance and re-filed in phase 1, two approved `ADVANCE` proposals that do not chain across phases (the second-round regression), a failed enactment recorded and retried |
| `SAIModules` | 18 | ERC-8004 identity: declaration, wallet move and reinstatement; agent 0 and the full id range; the bonded declaration of Section 14.2 — a declaration that counts only in the swarm it names (a holder declares, bonds and waits a maturity in each swarm; a borrower whose declaration matured unwatched takes one seat, and its next loan finds nothing in another swarm), the initiator role refused even on a declaration made in advance for the identifier the registry assigns next, wrong bond and zero swarm, one standing declaration per account and per agent in each swarm (the same agent may back another account in another swarm), no count in the block of the declaration or before its maturity, a two-step withdrawal (counting ends at the request, the refund a maturity later and only to a holder, to an address the account names), voiding after a sale, a moved operator wallet or a lapse during a withdrawal (tip to the voider, the rest kept by the module, a self-void returning only the tip), an agent lent twice by a flash lender and voided by a watcher, a rental that keeps the bond only when nobody looks, a member reinstated with a borrowed agent, gas sweeps over a costly owner lookup, a costly wallet lookup and a registry that catches its own starved lookup (each sweep hits both a starved and an answered read, and never voids a holder), a failing registry that suspends nobody, takes no bond and makes `expel` refuse, an agent that no longer exists; trust-assertion level, identity state (stale, retired), composite all/any, a composite whose pending part decides nothing another part decides, allowlist ownership |
| `SAICaseA` | 3 | tender-bound cooperative swarm end to end (council admission, swarm account as fulfiller, acceptance pays the account, tender adapter concludes `ACHIEVED`, allocation from the account, recovery address set before dissolution, dissolution, representation refused after dissolution, remainder recovered through the account's own rule); cancellation -> `ABANDONED`; expiry -> `FAILED` |
| `SAICaseB` | 2 | two-phase tender end to end (open bidding, challenge suspends an ineligible bidder, `SELECT` into closed execution, substitution, milestones, conclusion); the chamber cannot advance an ineligible bidder |
| `SAIVectors` | 5 | `spec-hash.json`, `join-digest.json`, `term-ids.json`, `interface-ids.json` re-derived in Solidity; the live registry's `joinDigest` matches the convention |

The fixtures under `test/fixtures/` are unmodified copies of the ERC-8436 reference registries (`ethereum/ERCs` `assets/erc-8436/contracts` at `4dec821b`) and of the token-bound task tender kernel (`garyyang-finchip/task-token-standard` at `3196db87`); see `test/fixtures/README.md`.

### Review regressions

The findings raised on Ethereum Magicians topic 29998 are covered by named tests, so the record can be read against the thread: `test_commitmentOrObjectiveChangeIsMaterialByConstruction` (post 2, SergeevDmitry); `test_challengeGasStarvedCatchingModuleIsUnevaluable`, `test_challengeReinstatesOnEvidence` and `test_expelReevaluatesTheModule` (post 3, Zealynx); `test_nobodyIsAuthorizedAfterDissolution` and `test_accountRecoveryAfterDissolution` (post 4, Revinand); `test_twoApprovedAdvancesDoNotChainAcrossPhases` and `test_proposalApprovedInAnEarlierPhaseIsRefused` (post 9, Revinand — the same sequence ran on Sepolia as Case R). Post 8 (Zealynx, balances borrowed within a transaction) changed the module rule in the text, and post 15 (Zealynx) found that the identity module's live `ownerOf` was such an input and that proof-backed modules needed to revert while their evidence is pending (revision 2.3): `test_erc8004Eligibility_agentBorrowedTwiceForfeitsTheBond`, `test_erc8004Eligibility_rentalKeepsTheBondOnlyIfNobodyLooks`, `test_erc8004Eligibility_maturityAndTwoStepWithdrawal`, `test_erc8004Eligibility_lapseForfeitsTheBond`, `test_erc8004Eligibility_oneAgentOneDeclaration`, `test_erc8004Eligibility_selfVoidAfterBorrowedReinstatementReturnsTheTip`, `test_erc8004Eligibility_starvedReadsAreNoLapse`, `test_erc8004Eligibility_registryOutageSuspendsNobody`, `test_erc8004Eligibility_nonexistentAgentIsHeldByNobody`, `test_compositeAnswersThreeValued`, `test_pendingEvidenceSuspendsNobody` and `test_lateEvidenceDoesNotHoldOffExpel`. Each fix was also run weakened to show what its regression guards: with the void removed from the borrowing regression, the second loan is admitted (a declaration date plus a minimum hold is not enough); with the whole bond paid to the voider, a self-void after a borrowed rental or reinstatement recovers the bond; without the gas check after a read that names someone else, or with every failed read taken for "nobody", the starvation sweeps and the outage test fail; and a composite that reverts on its first undecided part fails the three-valued test. Post 17 (Zealynx) found that one declaration served every swarm binding the instance and that the pending-state bounds covered only the account's own acts (revision 2.4): `test_erc8004Eligibility_declarationServesOneSwarm`, `test_erc8004Eligibility_initiatorRoleIsNotServed`, `test_appealsByAnyoneDoNotHoldOffExpel` and `test_failedEvidenceStandsUntilAccepted`, with the two evidence tests of revision 2.3 moved to the fixed schedule. Weakened again: with one key for every swarm, five identity tests fail, the second swarm's join among them; with the initiator role served, a declaration made in advance on the next identifier passes the formation check; with a final deadline that cuts a dispute opened in time short, with an appeal that reopens a pending state, or with a later pending piece of evidence allowed to hide a failed one, the evidence tests fail. The independent review of revision 2.4 also found two checks the reference registry lacked (revision 2.5): `test_selectCannotCarryIntoTheInitiatorRole` and `test_succeedRefusesAMemberListedTwice`; with either check removed, its regression fails and the other still passes.

## Sizes (runtime bytes, `forge build --sizes`)

| Contract | Runtime | Margin to EIP-170 |
|---|---|---|
| SwarmRegistry | 16,480 | 8,096 |
| LifecycleLib (revision 2.5) | 20,991 | 3,585 |
| MembershipLib | 12,047 | 12,529 |
| ResourceLib | 4,819 | 19,757 |
| SpecValidator | 2,759 | 21,817 |
| SwarmDecisionAdapter | 12,319 | 12,257 |
| SwarmTenderAdapter | 3,753 | 20,823 |
| SwarmAccount | 2,672 | 21,904 |
| ERC8004Eligibility (revision 2.4) | 3,875 | 20,701 |
| CompositeEligibility (revision 2.3) | 919 | 23,657 |
| other eligibility modules | 457 - 1,128 | — |

## Vectors

`node tools/vectors.js` regenerates `assets/erc-8447/vectors/`. Charter hashes are computed by the JavaScript canonicalizer in the tool and cross-checked by an independent Python canonicalizer; spec hashes by ethers v6 and re-derived by `abi.encode` in Solidity; interface identifiers by XOR over the compiled ABIs and by `type(I).interfaceId`.

| Vector | Values |
|---|---|
| `interface-ids.json` | `ISwarmRegistry` `0x085203a4`, `IEligibility` `0xd0ede3d8`, `ISwarmAccount` `0x25e98353`, `IResourceAdapter` `0x8e20b298` |
| `charter-hash.json` | cooperative tender pack `0xe1521d9b...0f07` (commitment `0x8959f292...2b49`), two-phase tender pack `0x7726c87a...c435` (commitment `0x3ff5ac7d...d801`) |
| `join-digest.json` | three digests across seat epochs 0 and 1 and phases 0 and 1 |
| `spec-hash.json` | a minimal single-phase gated spec and a two-phase tender spec, with their ABI encodings |
| `term-ids.json` | dimensions, fourteen base terms, roles, origins, resource kinds, decision-point questions, effects, digest kinds |

## Lint

- `eipw` 0.11.0 under the ERCs config (`default_lints` and `default_modifiers` from `config/eipw.toml`) over `ERCS/erc-8447.md`, in a corpus merged the way the ERCs CI merges it (every `ethereum/EIPs` and `ethereum/ERCs` proposal resolvable as `ERCS/eip-N.md`): **0 findings** for revision 2.5, as for the merged revisions 2.2, 2.3 and 2.4. `codespell` with the ERCs whitelist over the changed files: clean.
- `python3 scripts/make-filing-package.py --allow-tbd`: package ok (38 files), preamble order and limits, required sections, CC0 line, no smart quotes, no external links outside `rfc-editor.org`, first mentions linked, no proposal reference in backticks, no RFC 2119 keywords in Security Considerations, asset links resolve, no CJK characters in any shipped file.
- Both example packs validate against `swarm-pack.schema.json` (JSON Schema 2020-12).
- solc warnings: none in the proposal's contracts. forge-lint over them: style and gas notes (immutables not in SCREAMING_SNAKE_CASE, unaliased plain imports of `SAIErrors.sol`, inline-assembly `keccak256` suggestions, two mixed-case names) and one `unsafe-typecast` note on a cast that is range-checked on the line before (`SwarmDecisionAdapter._consumerDeadline`).

## Sepolia run (2026-10-19)

The same step list run against Sepolia: `docs/sepolia-evidence.md` (71 transactions, all successful; exact Sourcify matches for the ten deployed contracts; final state read back and checked against the packs in `deployments/sepolia/`). Case R (2026-10-22, `--case-r`): the revision-2.2 adapter deployed and the second-round regression run on-chain — 35 transactions, of which the two refusals the step list expects (`SAIDecision: phase changed`, read back by replaying each call at its block) and 33 successes. The rehearsal of that list against a local anvil (`tools/sepolia/run.js direct --fixtures`) deployed the vendored fixtures first and finished with the same final states; its gas figures are the "vs rehearsal" column of the record.
