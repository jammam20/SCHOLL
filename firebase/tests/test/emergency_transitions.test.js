// Phase 1 (Emergency deadlock) security proof.
//
// Proves the state-machine fix end to end at the rules layer:
// (1) resolving an emergency returns the trip to the status it had
// before the emergency — and only the school admin may do it;
// (2) a driver attempting `emergency -> active/paused` is still refused
// with 403, exactly as the 27 November test saw for a data-layer patch;
// (3) the driver keeps their old exits (`emergency -> completed/
// cancelled`) and can still raise an emergency in the first place;
// (4) the admin's resolve is one atomic transaction: the emergency
// record flips to resolved AND the trip flips to `statusBeforeEmergency`
// together, so the two can never land apart (that split is the deadlock).
//
// Each test seeds its own fresh trip + emergency record, so the file is
// hermetic across repeated runs on a dirty emulator (see X1/X2: fixed
// doc ids + leftover data turned creates into updates there).
'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { assertFails, assertSucceeds } = require('@firebase/rules-unit-testing');
const {
  doc,
  setDoc,
  updateDoc,
  getDoc,
  runTransaction,
  serverTimestamp,
  collection,
} = require('firebase/firestore');
const { makeTestEnv, seed } = require('./helpers');

const SCHOOL = 'school-emerg';
const ADMIN = 'admin-1';
const DRIVER = 'driver-1';
const BUS = 'bus-1';

let testEnv;

test.before(async () => {
  testEnv = await makeTestEnv();
  await seed(testEnv, async (db) => {
    await setDoc(doc(db, `schools/${SCHOOL}`), { id: SCHOOL, isActive: true });
    await setDoc(doc(db, `schools/${SCHOOL}/members/${ADMIN}`), {
      uid: ADMIN,
      schoolId: SCHOOL,
      role: 'admin',
      status: 'approved',
      isActive: true,
    });
    await setDoc(doc(db, `schools/${SCHOOL}/members/${DRIVER}`), {
      uid: DRIVER,
      schoolId: SCHOOL,
      role: 'driver',
      status: 'approved',
      isActive: true,
    });
  });
});

test.after(async () => {
  await testEnv.cleanup();
});

/**
 * A trip stuck in `emergency` with a live emergency record, exactly as
 * the driver app leaves it after raising one. Returns the ids so each
 * test works on its own isolated pair.
 */
async function seedEmergencyTrip(tripId, statusBeforeEmergency) {
  await seed(testEnv, async (db) => {
    await setDoc(doc(db, `schools/${SCHOOL}/trips/${tripId}`), {
      id: tripId,
      schoolId: SCHOOL,
      busId: BUS,
      driverId: DRIVER,
      status: 'emergency',
    });
    await setDoc(
      doc(db, `schools/${SCHOOL}/trips/${tripId}/emergencies/em-1`),
      {
        schoolId: SCHOOL,
        tripId,
        driverId: DRIVER,
        busId: BUS,
        type: 'vehicle_breakdown',
        status: 'active',
        statusBeforeEmergency,
        latitude: 30.0,
        longitude: 31.0,
        createdAt: new Date(),
      },
    );
  });
  return { tripId, emergencyId: 'em-1' };
}

async function readTripAsAdmin(tripId) {
  let data = null;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const snap = await getDoc(
      doc(context.firestore(), `schools/${SCHOOL}/trips/${tripId}`),
    );
    data = snap.data();
  });
  return data;
}

async function readEmergencyAsAdmin(tripId, emergencyId) {
  let data = null;
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const snap = await getDoc(
      doc(
        context.firestore(),
        `schools/${SCHOOL}/trips/${tripId}/emergencies/${emergencyId}`,
      ),
    );
    data = snap.data();
  });
  return data;
}

/** Mirrors the admin app's EmergenciesRepository.resolveEmergency exactly. */
async function adminResolveTrip(db, tripId, emergencyId, resumeStatus) {
  const tripRef = doc(db, `schools/${SCHOOL}/trips/${tripId}`);
  const emergencyRef = doc(
    db,
    `schools/${SCHOOL}/trips/${tripId}/emergencies/${emergencyId}`,
  );
  return runTransaction(db, async (transaction) => {
    const emergencySnap = await transaction.get(emergencyRef);
    if (!emergencySnap.exists()) throw new Error('emergency not found');
    const tripSnap = await transaction.get(tripRef);
    if (!tripSnap.exists()) throw new Error('trip not found');
    if (tripSnap.data().status !== 'emergency') {
      throw new Error('trip is not in an emergency');
    }
    transaction.update(emergencyRef, {
      status: 'resolved',
      resolvedAt: serverTimestamp(),
      resolvedBy: ADMIN,
    });
    transaction.update(tripRef, {
      status: resumeStatus,
      updatedAt: serverTimestamp(),
    });
    transaction.set(doc(collection(tripRef, 'events')), {
      type: 'emergency_resolved',
      resolvedBy: ADMIN,
      createdAt: serverTimestamp(),
    });
  });
}

test('emergency_transitions: the driver CANNOT flip a trip emergency -> active (still 403)', async () => {
  const { tripId } = await seedEmergencyTrip('trip-drv-active', 'active');
  const asDriver = testEnv.authenticatedContext(DRIVER).firestore();
  await assertFails(
    updateDoc(doc(asDriver, `schools/${SCHOOL}/trips/${tripId}`), {
      status: 'active',
    }),
  );
});

test('emergency_transitions: the driver CANNOT flip a trip emergency -> paused (still 403)', async () => {
  const { tripId } = await seedEmergencyTrip('trip-drv-paused', 'paused');
  const asDriver = testEnv.authenticatedContext(DRIVER).firestore();
  await assertFails(
    updateDoc(doc(asDriver, `schools/${SCHOOL}/trips/${tripId}`), {
      status: 'paused',
    }),
  );
});

test('emergency_transitions: the school admin CAN flip a trip emergency -> active', async () => {
  const { tripId } = await seedEmergencyTrip('trip-adm-active', 'active');
  const asAdmin = testEnv.authenticatedContext(ADMIN).firestore();
  await assertSucceeds(
    updateDoc(doc(asAdmin, `schools/${SCHOOL}/trips/${tripId}`), {
      status: 'active',
    }),
  );
});

test('emergency_transitions: the school admin CAN flip a trip emergency -> paused', async () => {
  const { tripId } = await seedEmergencyTrip('trip-adm-paused', 'paused');
  const asAdmin = testEnv.authenticatedContext(ADMIN).firestore();
  await assertSucceeds(
    updateDoc(doc(asAdmin, `schools/${SCHOOL}/trips/${tripId}`), {
      status: 'paused',
    }),
  );
});

test('emergency_transitions: the driver CANNOT resolve the emergency record', async () => {
  const { tripId, emergencyId } = await seedEmergencyTrip(
    'trip-drv-resolve',
    'active',
  );
  const asDriver = testEnv.authenticatedContext(DRIVER).firestore();
  await assertFails(
    updateDoc(
      doc(
        asDriver,
        `schools/${SCHOOL}/trips/${tripId}/emergencies/${emergencyId}`,
      ),
      { status: 'resolved', resolvedAt: serverTimestamp(), resolvedBy: DRIVER },
    ),
  );
});

test('emergency_transitions: the school admin CAN resolve the emergency record', async () => {
  const { tripId, emergencyId } = await seedEmergencyTrip(
    'trip-adm-resolve',
    'active',
  );
  const asAdmin = testEnv.authenticatedContext(ADMIN).firestore();
  await assertSucceeds(
    updateDoc(
      doc(
        asAdmin,
        `schools/${SCHOOL}/trips/${tripId}/emergencies/${emergencyId}`,
      ),
      { status: 'resolved', resolvedAt: serverTimestamp(), resolvedBy: ADMIN },
    ),
  );
});

test('emergency_transitions: admin resolve resumes an active trip to active (one transaction)', async () => {
  const { tripId, emergencyId } = await seedEmergencyTrip(
    'trip-resume-active',
    'active',
  );
  const asAdmin = testEnv.authenticatedContext(ADMIN).firestore();
  await assertSucceeds(
    adminResolveTrip(asAdmin, tripId, emergencyId, 'active'),
  );

  const trip = await readTripAsAdmin(tripId);
  assert.equal(trip.status, 'active', 'the trip must be active again');
  const emergency = await readEmergencyAsAdmin(tripId, emergencyId);
  assert.equal(emergency.status, 'resolved', 'the record must be resolved');
});

test('emergency_transitions: admin resolve resumes a paused trip to paused (one transaction)', async () => {
  const { tripId, emergencyId } = await seedEmergencyTrip(
    'trip-resume-paused',
    'paused',
  );
  const asAdmin = testEnv.authenticatedContext(ADMIN).firestore();
  await assertSucceeds(
    adminResolveTrip(asAdmin, tripId, emergencyId, 'paused'),
  );

  const trip = await readTripAsAdmin(tripId);
  assert.equal(trip.status, 'paused', 'the trip must be paused again');
  const emergency = await readEmergencyAsAdmin(tripId, emergencyId);
  assert.equal(emergency.status, 'resolved', 'the record must be resolved');
});

test('emergency_transitions: the driver CAN still raise an emergency (active -> emergency)', async () => {
  const tripId = 'trip-raise';
  await seed(testEnv, async (db) => {
    await setDoc(doc(db, `schools/${SCHOOL}/trips/${tripId}`), {
      id: tripId,
      schoolId: SCHOOL,
      busId: BUS,
      driverId: DRIVER,
      status: 'active',
    });
  });
  const asDriver = testEnv.authenticatedContext(DRIVER).firestore();
  const tripRef = doc(asDriver, `schools/${SCHOOL}/trips/${tripId}`);
  const emergencyRef = doc(collection(tripRef, 'emergencies'));
  await assertSucceeds(
    runTransaction(asDriver, async (transaction) => {
      transaction.set(emergencyRef, {
        schoolId: SCHOOL,
        tripId,
        driverId: DRIVER,
        busId: BUS,
        type: 'other',
        status: 'active',
        statusBeforeEmergency: 'active',
        latitude: 30.0,
        longitude: 31.0,
        createdAt: serverTimestamp(),
      });
      transaction.update(tripRef, {
        status: 'emergency',
        updatedAt: serverTimestamp(),
      });
    }),
  );

  const trip = await readTripAsAdmin(tripId);
  assert.equal(trip.status, 'emergency', 'the trip must be in emergency');
});

test('emergency_transitions: the driver CAN still complete a trip out of emergency', async () => {
  const { tripId } = await seedEmergencyTrip('trip-drv-complete', 'active');
  const asDriver = testEnv.authenticatedContext(DRIVER).firestore();
  await assertSucceeds(
    updateDoc(doc(asDriver, `schools/${SCHOOL}/trips/${tripId}`), {
      status: 'completed',
    }),
  );
});
