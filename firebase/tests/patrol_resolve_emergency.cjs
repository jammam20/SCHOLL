// Patrol E2E helper — Jammam Track, phase 7.
//
// Resolves the ACTIVE emergency on the return trip (patrol-trip-back)
// exactly the way the admin app does it (see
// apps/school_admin/lib/features/emergencies/data/emergencies_repository.dart
// `resolveEmergency`): one transaction flips the emergency record to
// resolved AND the trip back to its `statusBeforeEmergency`. It runs
// between two Patrol runs — the driver test raises the emergency, this
// script plays the admin, the next driver test proves the trip resumed.
//
// The admin app's own resolve path (and its authorization) is already
// proven by the rules tests (emergency_transitions 10/10); this script
// only moves local emulator state between runs, the same way the 27
// November live test used a data-layer patch to recover from the
// deadlock. It never touches production.
//
// Run (emulators up, seed already applied):
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8180 \
//   NODE_PATH=<repo>/functions/node_modules node patrol_resolve_emergency.cjs
'use strict';

const admin = require('firebase-admin');

const PROJECT_ID = 'sharlok-ef2b4';
const SCHOOL_ID = 'patrol-school';
const TRIP_ID = 'patrol-trip-back';

async function main() {
  admin.initializeApp({ projectId: PROJECT_ID });
  const db = admin.firestore();
  const tripRef = db
    .collection('schools')
    .doc(SCHOOL_ID)
    .collection('trips')
    .doc(TRIP_ID);
  const emergenciesRef = tripRef.collection('emergencies');
  const active = await emergenciesRef
    .where('status', '==', 'active')
    .limit(1)
    .get();
  if (active.empty) {
    console.error(`no active emergency on ${TRIP_ID} — nothing to resolve`);
    process.exit(1);
  }
  const emergencyDoc = active.docs[0];
  const data = emergencyDoc.data();
  const resumeStatus = data.statusBeforeEmergency || 'active';
  console.log(
    `resolving emergency ${emergencyDoc.id} (${data.type || '?'}) — ` +
      `trip ${TRIP_ID} ${data.statusBeforeEmergency ? 'resumes to ' + resumeStatus : '(no statusBeforeEmergency recorded, falling back to active)'}`,
  );
  await db.runTransaction(async (transaction) => {
    transaction.update(emergencyDoc.ref, {
      status: 'resolved',
      resolvedAt: admin.firestore.FieldValue.serverTimestamp(),
      resolvedBy: 'patrol-admin',
      resolutionNote: 'Patrol E2E: resolved by the admin step between runs.',
    });
    transaction.update(tripRef, {
      status: resumeStatus,
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    transaction.set(tripRef.collection('events').doc(), {
      type: 'emergency_resolved',
      resolvedBy: 'patrol-admin',
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  });
  console.log(`trip ${TRIP_ID} is ${resumeStatus} again.`);
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
