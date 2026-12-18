# junkyard: disk encryption

- Every disk is LUKS2: the boot disk and the data drives.
- The boot disk unlocks by itself at boot, but only when **both** of these answer:
  1. **Tang**, a small key server on nuc.
  2. **The TPM** on junkyard's board, which checks that the firmware's Secure Boot state
     (PCR 7) hasn't changed.
- If either one is missing, the boot waits for the passphrase. The passphrase always works.
- The data drives unlock from a keyfile on the encrypted boot disk, each with its own
  passphrase as the fallback. ZFS sits on top of the unlocked drives.
- LUKS, not ZFS's native encryption, which leaves dataset names and sizes readable.
- Secure Boot is off: the ZFS kernel module isn't signed, and the kernel would refuse it.

So the box unlocks by itself at home, and nowhere else.

```mermaid
flowchart LR
    boot[junkyard boots] --> initramfs[initramfs: Clevis]
    initramfs -->|network| tang[Tang on nuc]
    initramfs --> tpm[TPM on junkyard's board]
    tang -->|share 1| combine{both shares?}
    tpm -->|share 2, if PCR 7 matches| combine
    combine -->|yes| unlocked[disk unlocks, boot continues]
    combine -->|no| prompt[passphrase prompt]
```

Clevis holds the unlock key split in two (Shamir's Secret Sharing, threshold 2): one share
needs Tang, the other the TPM. Tang never sees the key. Config: `ansible/playbooks/nbde.yml`.

## What happens when…

| Situation | Result |
|---|---|
| A normal boot at home | Unlocks by itself in seconds |
| nuc is down (say, it comes up after junkyard) | Waits, and unlocks by itself once nuc is back. Or type the passphrase |
| The whole box is taken and booted elsewhere | Passphrase prompt. Without it, the data stays locked |
| The boot disk alone is taken, or copied | Nothing unlocks |
| A data drive leaves the house (warranty return, sold) | Unreadable |
| A BIOS update, CMOS reset or TPM clear | Passphrase prompt once, then [re-bind Clevis](upkeep.md#re-binding-clevis) |
| junkyard's IP changes | Passphrase prompt, until the play runs with the new address |
