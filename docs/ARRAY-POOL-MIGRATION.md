# Array & Pool Identity Migration

[Back to the main README](../README.md)

## Overview

The December 2026 migration update extends the existing
Unraid Array Serial project with additional transaction
safety, runtime finalization, pool identity handling,
boot-device integration and post-reboot verification.

Its purpose is to make disk identity migrations more
predictable when an existing Unraid installation contains
a mixture of SATA, USB-SATA and NVMe devices.

The update does not replace the existing identity
normalization architecture. It extends the established
migration and installation workflow.

## Real-world incident

The update originated from a migration performed on a
production Unraid server running Unraid OS 7.4.1.

The server contained multiple USB-SATA disks, an internal
SATA SSD, an NVMe cache device and a USB boot device.

One defective data disk was removed from the array
configuration. The remaining disks were reassigned using
Unraid New Config, and parity reconstruction was required.

The subsequent identity migration exposed a previously
uncovered MD runtime state transition.

<table width="1012">
<tr>
<th width="350" align="left">Condition</th>
<th width="662" align="left">Observation</th>
</tr>
<tr>
<td width="350">Array configuration</td>
<td width="662">Existing array with reassigned data disks and one defective disk removed.</td>
</tr>
<tr>
<td width="350">Identity migration</td>
<td width="662">Migration from legacy device identifiers to normalized hardware identities.</td>
</tr>
<tr>
<td width="350">MD runtime</td>
<td width="662">The kernel MD subsystem reported STARTED after Phase B.</td>
</tr>
<tr>
<td width="350">Filesystem state</td>
<td width="662">Unraid filesystems remained stopped and unmounted.</td>
</tr>
<tr>
<td width="350">Web interface</td>
<td width="662">Starting the array failed because the MD subsystem was already started.</td>
</tr>
<tr>
<td width="350">Resolution</td>
<td width="662">Safely stop the inactive MD runtime before completing the migration transaction.</td>
</tr>
</table>

The observed state mismatch was:

```text
mdState=STARTED
fsState=Stopped
mdResync=0
```

This was a runtime lifecycle issue, not a filesystem
formatting requirement.

The corrective MD finalization procedure was successfully
executed on the affected server. After reboot, the array
could be started again with its normalized disk identities.

## MD runtime finalization

The new `md-migration-finalize.sh` module is integrated
into the Phase B transaction.

It checks the MD runtime state, rejects active parity
operations and checks for mounted array filesystems
before attempting to stop the MD subsystem.

The stop operation must be confirmed before the migration
transaction is finalized.

<table width="1012">
<tr>
<th width="350" align="left">Safety condition</th>
<th width="662" align="left">Required behavior</th>
</tr>
<tr>
<td width="350">MD already stopped</td>
<td width="662">No additional stop operation is required.</td>
</tr>
<tr>
<td width="350">MD started but inactive</td>
<td width="662">Stop the runtime and confirm the resulting STOPPED state.</td>
</tr>
<tr>
<td width="350">Active parity operation</td>
<td width="662">Reject finalization.</td>
</tr>
<tr>
<td width="350">Mounted array filesystems</td>
<td width="662">Reject finalization.</td>
</tr>
<tr>
<td width="350">Unexpected runtime state</td>
<td width="662">Abort instead of assuming that migration is safe.</td>
</tr>
</table>

## Migration architecture

### Phase A - Preparation

Phase A prepares the identity migration before reboot.

The combined migration workflow records the expected
array and pool identities, original slot assignments,
boot-device identity and persistent configuration backups.

The preparation stage requires a stopped array,
inactive parity operations and disabled array autostart.

The existing MD transaction mechanism prepares the
configuration for boot-time migration.

### Phase B - Boot-time MD migration

Phase B imports the expected disk identities into the
Unraid MD subsystem and verifies the resulting slot
assignments.

The existing parity policy remains part of the transaction:

<table width="1012">
<tr>
<th width="350" align="left">Parity policy</th>
<th width="662" align="left">Purpose</th>
</tr>
<tr>
<td width="350">PRESERVE</td>
<td width="662">Preserve parity validity where the migration prerequisites permit it.</td>
</tr>
<tr>
<td width="350">SYNC</td>
<td width="662">Require parity reconstruction when existing parity cannot safely be preserved.</td>
</tr>
</table>

The new finalization module addresses the MD runtime
state mismatch discovered during the real-world incident.

### Combined migration completion

After the boot-time MD migration, the explicit completion
stage processes the remaining pool identity changes.

The workflow uses the previously recorded target identity
baseline and checks the expected array and pool identities.

Pool configuration and the active identity baseline are
backed up before modification.

If completion fails, the workflow attempts to restore
the pool checkpoint when the runtime safety conditions
permit it.

### Post-reboot verification

The final verification stage checks the expected identity
baseline, array slot assignments, boot-device identity
and remaining pool migration requirements.

A recorded Linux boot ID is used to distinguish the
completion boot from the subsequent verification boot.

The persistent migration state is archived only after
the implemented verification checks succeed.

## Device identity coverage

<table width="1012">
<tr>
<th width="350" align="left">Device category</th>
<th width="662" align="left">Migration handling</th>
</tr>
<tr>
<td width="350">SATA disks and SSDs</td>
<td width="662">Hardware-based identity normalization using the existing SATA identity mechanism.</td>
</tr>
<tr>
<td width="350">USB-SATA disks</td>
<td width="662">Hardware identity handling through supported USB-SATA bridges and authorization rules.</td>
</tr>
<tr>
<td width="350">NVMe devices</td>
<td width="662">Existing NVMe identity support integrated into combined pool migration and verification.</td>
</tr>
<tr>
<td width="350">Cache and storage pools</td>
<td width="662">Pool identity migration with configuration checkpoints and baseline extension.</td>
</tr>
<tr>
<td width="350">USB boot device</td>
<td width="662">Existing flash identity normalization, boot-hook integration and canonical device-link verification.</td>
</tr>
</table>

NVMe and flash identity support are existing project
capabilities. This update integrates them more closely
with the migration workflow.

## Migration commands

The following commands use an already installed,
up-to-date project on the Unraid server.

Run them as root.

Before migration, create an independent flash backup,
stop the array and disable array autostart.

Do not format disks or manually declare parity valid
as a workaround for an identity migration problem.

### Prepare migration

```bash
bash /boot/config/custom/array-serial/unraid-orchestrator.sh --migrate-array
```

Review the preparation result before rebooting.

### Inspect migration status

```bash
bash /boot/config/custom/array-serial/unraid-orchestrator.sh --migration-status
```

This command reports persistent migration state.
It does not perform automatic recovery.

### Complete migration

After confirming successful Phase B execution:

```bash
bash /boot/config/custom/array-serial/unraid-orchestrator.sh --complete-migration
```

Keep the array stopped during completion.

If completion succeeds, reboot before final verification.

### Verify migration

```bash
bash /boot/config/custom/array-serial/unraid-orchestrator.sh --verify-migration
```

Only proceed with normal array operation after successful
verification and review of the applicable parity policy.

## Persistent migration status

<table width="1012">
<tr>
<th width="350" align="left">Status</th>
<th width="662" align="left">Meaning</th>
</tr>
<tr>
<td width="350"><code>NO_PENDING_COMBINED_MIGRATION</code></td>
<td width="662">No pending combined migration reference was found.</td>
</tr>
<tr>
<td width="350"><code>MD_RESUME_PENDING</code></td>
<td width="662">An MD boot-resume state is present and requires review.</td>
</tr>
<tr>
<td width="350"><code>COMPLETION_REVIEW_REQUIRED</code></td>
<td width="662">Confirm successful MD migration before running the completion stage.</td>
</tr>
<tr>
<td width="350"><code>POOL_RECOVERY_REQUIRED</code></td>
<td width="662">A pool checkpoint requires review before another completion attempt.</td>
</tr>
<tr>
<td width="350"><code>FINAL_VERIFICATION_PENDING</code></td>
<td width="662">Identity completion has been recorded. Reboot and final verification are required.</td>
</tr>
</table>

## Transaction safety and recovery

Persistent migration data is stored below:

```text
/boot/config/custom/array-serial/
```

The workflow records configuration backups, expected
identities, original slot assignments, transaction
references and integrity checksums.

MD rollback is guarded against restoring persistent
metadata while the MD runtime is active.

Pool rollback is separate from MD rollback and does
not intentionally restore or modify array super.dat.

An interrupted transaction must be reviewed before
starting another migration.

Do not manually remove migration state files simply
to bypass a safety check.

## Bootstrap distribution

The GitHub bootstrap now restricts project distribution
to shell scripts and udev rules.

Development tests, temporary backups and log files
are not required on an Unraid installation.

## Validation and limitations

<table width="1012">
<tr>
<th width="350" align="left">Validation area</th>
<th width="662" align="left">Result</th>
</tr>
<tr>
<td width="350">Real-world MD runtime correction</td>
<td width="662">Successfully executed on the affected Unraid 7.4.1 server.</td>
</tr>
<tr>
<td width="350">Automated regression testing</td>
<td width="662">All 14 local test suites passed before publication.</td>
</tr>
<tr>
<td width="350">Complete combined hardware workflow</td>
<td width="662">Not yet validated end-to-end on another physical Unraid server.</td>
</tr>
<tr>
<td width="350">Interrupted migration recovery</td>
<td width="662">Persistent status reporting and guarded rollback are available. Fully automatic recovery is not guaranteed.</td>
</tr>
</table>

Hardware behavior may differ between storage controllers,
USB-SATA bridges and Unraid versions.

Identity normalization does not repair defective disks
or replace independent backups.

If an unexpected migration condition occurs, stop and
preserve the transaction state and diagnostic logs.

## Reporting issues

Please report reproducible migration problems through
the project's [GitHub Issues](https://github.com/topa-LE/unraid-array-serial/issues).

Include the Unraid version, device transport types,
migration stage, relevant status output and error messages.

Remove credentials, license keys and other sensitive
information before publishing diagnostic output.

---

[Back to the main README](../README.md)
