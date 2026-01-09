TelePay is a simple, transparent on-chain billing system for telehealth consultations on Stacks (Clarity).
It lets patients request consultations, escrow funds in the contract, and approve release to providers after completion.
No cross-contract calls or traits are used — only native STX transfers and Clarity primitives.

## Core goals
- Transparent consultation requests and billing
- Escrowed deposits in STX held by the contract until approval
- Provider completion signaling and patient approval flow
- Optional protocol fee configurable by the contract owner

## Roles
- Patient: requests and funds a consultation, approves payment once satisfied
- Provider: registers and completes consultations to be paid
- Owner: contract deployer, can update protocol fee settings

## Lifecycle
1. Patient registers (optional) and requests a consultation with a provider, specifying price and notes.
2. Patient funds the consultation — STX are transferred from the patient to the contract as escrow.
3. Provider marks the consultation as completed.
4. Patient approves payout: the contract releases funds to the provider (minus optional fee to owner).
5. If the patient cancels before provider completion, a refund is possible.

## Main data structures
- providers: principal => { name, active }
- patients: principal => { active }
- consultations: id => {
    patient, provider, price-ustx, deposit-ustx,
    created-at, approval-deadline, status, notes
  }

Statuses are encoded as uint constants (e.g., 0=requested, 1=funded, 2=completed, 3=paid, 4=canceled, 5=refunded).

## Important functions (public)
- register-provider(name)
- set-provider-active(active)
- register-patient()
- request-consultation(provider, price-ustx, notes)
- fund-consultation(id)
- provider-mark-complete(id)
- patient-approve(id)
- patient-cancel(id)
- refund(id)
- set-fee-bps(new-bps) [owner-only]

## Fees
A protocol fee (basis points) may be taken when releasing payments. Example: fee-bps=200 means 2% fee.
Fees are transferred to the owner principal.

## Building and checking
- Create contracts with Clarinet, then run `clarinet check` to validate Clarity syntax.
- This project ships with a single Clarity contract: `contracts/telepay.clar`.

## Run locally
- Install Clarinet per Hiro docs
- From the project root:
  - `clarinet check`

## Security considerations
- No cross-contract calls; only native STX transfers
- Consultations are immutable once paid out
- Keep notes sizes reasonable; avoid sensitive PHI on-chain

## License
MIT
