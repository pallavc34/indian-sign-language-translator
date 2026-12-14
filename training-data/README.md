# Training-data contributions

This directory contains guidance, not a dataset. Do not commit raw videos,
photographs, faces, voice recordings, or private corpus copies here. The
existing static A–Z and 1–9 corpus is not redistributed by this repository;
its provenance and terms must be confirmed before any derived model is shipped.

## What we want next

The camera prototype currently covers static A–Z and digits 1–9 only. Future
contributors can propose isolated whole-word signs such as `hello` or `sorry`.
One clip should contain one signer, one prompted sign, and one clearly bounded
performance. Whole-word data is an addition to the fingerspelling baseline, not
evidence that the app understands ISL grammar or translates continuous signing.

Open an issue before recording. Include the proposed sign, dialect/context,
number of consenting signers, capture conditions, and whether you can provide
raw-video access privately or only a reviewed derivative. Maintainers will
approve the schema before a pull request is prepared.

## Required consent and rights

Every person visible or audible in a recording must give informed, written
consent covering:

- the exact sign/word and intended research/software use;
- storage, review, modification, and publication of the submitted derivative;
- the chosen licence (for example CC BY 4.0 for data, if the contributor can
  grant those rights);
- withdrawal contact and a practical removal process before a release;
- any compensation, attribution, or accessibility accommodations.

Do not record minors, bystanders, distinctive documents, addresses, screens,
or speech unless a maintainer has approved a separate consent and redaction
plan. A contributor must not grant rights they do not own.

## Anonymization and capture

Prefer a cropped hand-only frame against a plain background. Remove faces,
names, voices, screens, EXIF/GPS metadata, filenames containing identities, and
other identifying context before sharing. Keep raw videos outside Git and
outside public CI. If isolated video is needed for review, store it in an
access-controlled location and submit only a reviewed, consented derivative or
landmark fixture; never put credentials or private URLs in the repository.

Capture one sign at a time with a visible start/end boundary, stable lighting,
the camera orientation recorded, and no cuts within a clip. Do not horizontally
flip a recording without recording that transformation in metadata and keeping
handedness semantics explicit.

## Minimal metadata

Use one metadata row per clip, with no personal identity fields:

```text
clip_id,sign_label,language_or_dialect,signer_id_hash,handedness,
device_model,os_version,camera_orientation,frame_rate,resolution,
capture_date_yyyy_mm,consent_record_id,licence,anonymization,
review_status,notes
```

`signer_id_hash` must be a maintainer-issued pseudonym, not an email, phone
number, or reversible identifier. `consent_record_id` points to an access-
controlled consent record and must not contain the document itself.

## Quality checklist

Before proposing a sample, verify that the label is correct with a signer or
qualified reviewer; hands are fully visible; the sign is isolated; frames are
sharp enough to track; left/right handedness is recorded; orientation and frame
rate are known; no person or identifying metadata leaks; and train/validation/
test clips can be separated by signer and recording session. Near-duplicate
frames from one continuous clip must never be randomly split across evaluation
sets.

For word signs, record signer-disjoint and session-disjoint splits. Report
coverage, rejected/ambiguous clips, per-class recall, and the exact extractor,
model, and preprocessing version. A high score on one signer is not a general
accuracy claim.

## Pull-request contents

A data-related PR should contain only the approved metadata schema, a small
reviewed fixture if the maintainer explicitly requests one, licence/consent
documentation that contains no personal information, and updated evaluation
reports. It must not contain the original recording, raw training corpus,
private links, credentials, or generated cache/build directories.

Maintainers may reject a contribution when consent, provenance, rights,
anonymization, or quality evidence is incomplete. Removal requests take
priority over convenience; derived artifacts must be traceable to the source
clip IDs so they can be withdrawn when required.
