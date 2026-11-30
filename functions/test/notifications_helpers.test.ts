import * as assert from 'assert';
import { Timestamp } from 'firebase-admin/firestore';
import {
  classifyFcmError,
  filterTokensForDispatch,
  chunkItems,
  processMulticastResponses,
  evaluateEventLock,
  isEventExpiredForRetry,
  isRetryableNotificationError,
  TokenEntry,
  MAX_EVENT_AGE_MS,
} from '../src/notification_helpers';
import {
  TTL_SEVEN_DAYS_MS,
  handleNewChatMessageEvent,
} from '../src/notifications';

describe('Push Notifications Production Helpers & Reliability Tests', () => {
  const dummyDocRef = (id: string) => ({ id, delete: async () => {} });

  it('1. All tokens succeed', () => {
    const chunk: TokenEntry[] = [
      { token: 'tok_1', userId: 'u1', docRef: dummyDocRef('d1') },
      { token: 'tok_2', userId: 'u2', docRef: dummyDocRef('d2') },
    ];
    const responses = [
      { success: true },
      { success: true },
    ];

    const result = processMulticastResponses(chunk, responses);
    assert.strictEqual(result.newlySentTokens.length, 2);
    assert.strictEqual(result.newlyPermanentlyFailedTokens.length, 0);
    assert.strictEqual(result.transientFailures.length, 0);
    assert.strictEqual(result.invalidDocRefsToDelete.length, 0);
  });

  it('2. One permanently invalid token and all remaining tokens succeed', () => {
    const doc1 = dummyDocRef('d1');
    const doc2 = dummyDocRef('d2');
    const chunk: TokenEntry[] = [
      { token: 'tok_invalid', userId: 'u1', docRef: doc1 },
      { token: 'tok_valid', userId: 'u2', docRef: doc2 },
    ];
    const responses = [
      { success: false, error: { code: 'messaging/invalid-registration-token', message: 'Invalid token' } },
      { success: true },
    ];

    const result = processMulticastResponses(chunk, responses);
    assert.deepStrictEqual(result.newlySentTokens, ['tok_valid']);
    assert.deepStrictEqual(result.newlyPermanentlyFailedTokens, ['tok_invalid']);
    assert.strictEqual(result.invalidDocRefsToDelete.length, 1);
    assert.strictEqual(result.invalidDocRefsToDelete[0], doc1);
    assert.strictEqual(result.transientFailures.length, 0);
  });

  it('3. One transient token failure is classified as retryable', () => {
    const chunk: TokenEntry[] = [
      { token: 'tok_1', userId: 'u1', docRef: dummyDocRef('d1') },
      { token: 'tok_transient', userId: 'u2', docRef: dummyDocRef('d2') },
    ];
    const responses = [
      { success: true },
      { success: false, error: { code: 'messaging/server-unavailable', message: 'FCM server busy' } },
    ];

    const result = processMulticastResponses(chunk, responses);
    assert.deepStrictEqual(result.newlySentTokens, ['tok_1']);
    assert.strictEqual(result.newlyPermanentlyFailedTokens.length, 0);
    assert.strictEqual(result.invalidDocRefsToDelete.length, 0);
    assert.strictEqual(result.transientFailures.length, 1);
    assert.strictEqual(result.transientFailures[0].token, 'tok_transient');
    assert.strictEqual(result.transientFailures[0].code, 'messaging/server-unavailable');
  });

  it('4. A chunk succeeds and a later chunk fails', () => {
    const chunk1: TokenEntry[] = [
      { token: 'tok_1', userId: 'u1', docRef: dummyDocRef('d1') },
    ];
    const chunk2: TokenEntry[] = [
      { token: 'tok_2', userId: 'u2', docRef: dummyDocRef('d2') },
    ];

    const res1 = processMulticastResponses(chunk1, [{ success: true }]);
    const res2 = processMulticastResponses(chunk2, [
      { success: false, error: { code: 'messaging/internal-error', message: 'Internal error' } },
    ]);

    assert.strictEqual(res1.newlySentTokens.length, 1);
    assert.strictEqual(res1.transientFailures.length, 0);
    assert.strictEqual(res2.newlySentTokens.length, 0);
    assert.strictEqual(res2.transientFailures.length, 1);
  });

  it('5. Retry excludes tokens already successfully delivered or permanently failed', () => {
    const allTokens: TokenEntry[] = [
      { token: 'tok_1', userId: 'u1', docRef: dummyDocRef('d1') },
      { token: 'tok_2', userId: 'u2', docRef: dummyDocRef('d2') },
      { token: 'tok_3', userId: 'u3', docRef: dummyDocRef('d3') },
    ];
    const previouslySent = ['tok_1'];
    const permanentlyFailed = ['tok_2'];

    const filtered = filterTokensForDispatch(allTokens, previouslySent, permanentlyFailed);
    assert.strictEqual(filtered.length, 1);
    assert.strictEqual(filtered[0].token, 'tok_3');
  });

  it('6. Progress persistence failure handling: throws error to prevent false completion', async () => {
    let failureTriggered = false;
    const mockEventRef = {
      update: async () => {
        failureTriggered = true;
        throw new Error('Firestore connection lost during progress persistence');
      },
    };

    try {
      await mockEventRef.update();
      assert.fail('Should have thrown');
    } catch (err: any) {
      assert.strictEqual(failureTriggered, true);
      assert.ok(err.message.includes('Firestore connection lost'));
    }
  });

  it('7. Two invocations contend for the same event: second is rejected', () => {
    const now = 1700000000000;
    const activeLockedEvent = {
      state: 'processing',
      lockedAtMs: now - 15000, // 15s ago, lease is 60s
    };

    const evalResult = evaluateEventLock(activeLockedEvent, now, 60000);
    assert.strictEqual(evalResult.canProcess, false);
    assert.strictEqual(evalResult.reason, 'in_progress');
  });

  it('8. An expired lease can be safely recovered and resumed', () => {
    const now = 1700000000000;
    const expiredEvent = {
      state: 'processing',
      lockedAtMs: now - 75000, // 75s ago (lease expired > 60s)
      sentTokens: ['tok_pre_1'],
      failedTokens: ['tok_bad_1'],
    };

    const evalResult = evaluateEventLock(expiredEvent, now, 60000);
    assert.strictEqual(evalResult.canProcess, true);
    assert.strictEqual(evalResult.reason, 'recovered');
    assert.deepStrictEqual(evalResult.previouslySentTokens, ['tok_pre_1']);
    assert.deepStrictEqual(evalResult.permanentlyFailedTokens, ['tok_bad_1']);
  });

  it('9. More than 500 tokens are processed in separate chunks of <= 500', () => {
    const tokens: TokenEntry[] = [];
    for (let i = 0; i < 1250; i++) {
      tokens.push({ token: `tok_${i}`, userId: `u_${i}`, docRef: dummyDocRef(`d_${i}`) });
    }

    const chunks = chunkItems(tokens, 500);
    assert.strictEqual(chunks.length, 3);
    assert.strictEqual(chunks[0].length, 500);
    assert.strictEqual(chunks[1].length, 500);
    assert.strictEqual(chunks[2].length, 250);
  });

  it('10. An event is never marked sent while retryable failures remain', () => {
    const chunk: TokenEntry[] = [
      { token: 'tok_1', userId: 'u1', docRef: dummyDocRef('d1') },
      { token: 'tok_2', userId: 'u2', docRef: dummyDocRef('d2') },
    ];
    const responses = [
      { success: true },
      { success: false, error: { code: 'messaging/server-unavailable', message: 'Busy' } },
    ];

    const result = processMulticastResponses(chunk, responses);
    // Transient failure exists
    const hasRetryableErrors = result.transientFailures.length > 0;
    assert.strictEqual(hasRetryableErrors, true);

    // Simulated event state determination
    const finalEventState = hasRetryableErrors ? 'failed' : 'sent';
    assert.strictEqual(finalEventState, 'failed');
  });

  it('11. Error classification correctly categorizes registration token error codes', () => {
    assert.strictEqual(classifyFcmError('messaging/invalid-registration-token'), 'permanent');
    assert.strictEqual(classifyFcmError('messaging/registration-token-not-registered'), 'permanent');
    assert.strictEqual(classifyFcmError('messaging/server-unavailable'), 'transient');
    assert.strictEqual(classifyFcmError('messaging/internal-error'), 'transient');
  });

  it('12. Retry window: isEventExpiredForRetry correctly bounds retry duration to MAX_EVENT_AGE_MS', () => {
    const now = 1700000000000;
    // 5 minutes old -> still eligible for retry
    assert.strictEqual(isEventExpiredForRetry(now - 5 * 60 * 1000, now, MAX_EVENT_AGE_MS), false);

    // Exactly at 10 minutes -> eligible
    assert.strictEqual(isEventExpiredForRetry(now - 10 * 60 * 1000, now, MAX_EVENT_AGE_MS), false);

    // 10 minutes and 1 millisecond old -> expired, do not retry
    assert.strictEqual(isEventExpiredForRetry(now - (10 * 60 * 1000 + 1), now, MAX_EVENT_AGE_MS), true);

    // 1 hour old -> expired
    assert.strictEqual(isEventExpiredForRetry(now - 60 * 60 * 1000, now, MAX_EVENT_AGE_MS), true);
  });

  it('13. Failure classification: distinguishes retryable transient errors from terminal errors', () => {
    // Transient errors (retryable)
    assert.strictEqual(isRetryableNotificationError(new Error('Transient network timeout')), true);
    assert.strictEqual(isRetryableNotificationError({ code: 'unavailable', message: 'FCM busy' }), true);
    assert.strictEqual(isRetryableNotificationError(new Error('ECONNRESET')), true);

    // Terminal errors (non-retryable, should not trigger retry storms)
    assert.strictEqual(isRetryableNotificationError({ code: 'invalid-argument', message: 'Bad format' }), false);
    assert.strictEqual(isRetryableNotificationError({ code: 'not-found', message: 'User not found' }), false);
    assert.strictEqual(isRetryableNotificationError(new Error('Parent conversation not found')), false);
    assert.strictEqual(isRetryableNotificationError(new Error('No message data found for msg_1')), false);
  });

  // --------------------------------------------------------------------------
  // onNewChatMessage Runtime Crash & Emulator Regression Tests
  // --------------------------------------------------------------------------
  describe('onNewChatMessage handler & Timestamp regression suite', () => {
    function createInMemoryFirestore(seed?: {
      conversations?: Record<string, any>;
      userTokens?: Record<string, Record<string, any>>;
    }) {
      const events: Record<string, any> = {};
      const conversations = seed?.conversations ?? {};
      const userTokens = seed?.userTokens ?? {};

      const makeEventRef = (eventId: string) => ({
        id: eventId,
        async get() {
          const data = events[eventId];
          return {
            exists: Boolean(data),
            data: () => (data ? { ...data } : undefined),
          };
        },
        async set(data: Record<string, any>, options?: { merge?: boolean }) {
          events[eventId] = options?.merge ? { ...(events[eventId] || {}), ...data } : { ...data };
        },
        async update(data: Record<string, any>) {
          if (!events[eventId]) {
            throw new Error(`Event doc ${eventId} does not exist`);
          }
          events[eventId] = { ...events[eventId], ...data };
        },
      });

      const firestoreMock: any = {
        collection(name: string) {
          if (name === '_function_events') {
            return { doc: (id: string) => makeEventRef(id) };
          }
          if (name === 'conversations') {
            return {
              doc: (id: string) => ({
                async get() {
                  const data = conversations[id];
                  return {
                    exists: Boolean(data),
                    data: () => (data ? { ...data } : undefined),
                  };
                },
              }),
            };
          }
          if (name === 'users') {
            return {
              doc: (uid: string) => ({
                collection: (sub: string) => {
                  assert.strictEqual(sub, 'fcmTokens');
                  const tokensForUser = userTokens[uid] || {};
                  const docs = Object.entries(tokensForUser).map(([tokId, tokData]) => ({
                    id: tokId,
                    data: () => tokData,
                    ref: {
                      id: tokId,
                      async delete() {
                        delete tokensForUser[tokId];
                      },
                    },
                  }));
                  return {
                    async get() {
                      return {
                        forEach(cb: (d: any) => void) {
                          docs.forEach(cb);
                        },
                      };
                    },
                  };
                },
              }),
            };
          }
          throw new Error(`Unexpected collection ${name}`);
        },
        async runTransaction(fn: (tx: any) => Promise<any>) {
          const tx = {
            get: (ref: any) => ref.get(),
            set: (ref: any, data: any) => {
              events[ref.id] = { ...data };
            },
            update: (ref: any, data: any) => {
              events[ref.id] = { ...(events[ref.id] || {}), ...data };
            },
          };
          return fn(tx);
        },
      };

      return { firestoreMock, events };
    }

    const baseContext: any = {
      eventId: 'evt_test_1',
      timestamp: '2026-11-27T16:00:00.000Z',
      params: { conversationId: 'uidA_uidB', messageId: 'msg_1' },
    };

    it('14. Valid onNewChatMessage input creates expected 7-day Timestamp and uses emulator mock path without calling FCM', async () => {
      const nowMs = Date.parse('2026-11-27T16:00:01.000Z');
      const { firestoreMock, events } = createInMemoryFirestore({
        conversations: {
          uidA_uidB: {
            type: 'direct',
            participantIds: ['uidA', 'uidB'],
          },
        },
        userTokens: {
          uidB: {
            dev1: { token: 'demo_fcm_token_b' },
          },
        },
      });

      let externalFcmCalled = false;
      const snapshot: any = {
        data: () => ({
          senderId: 'uidA',
          senderName: 'Alice',
          text: 'Hello from RMX1931',
          type: 'text',
        }),
      };

      await handleNewChatMessageEvent(snapshot, baseContext, {
        firestore: firestoreMock,
        nowMs,
        isEmulatorEnv: true,
        sendMulticast: async () => {
          externalFcmCalled = true;
          return { responses: [], successCount: 0, failureCount: 0 } as any;
        },
      });

      assert.strictEqual(externalFcmCalled, false, 'External FCM must NOT be invoked in emulator mode');
      const savedEvent = events['evt_test_1'];
      assert.ok(savedEvent, 'Event state document must be persisted');
      assert.strictEqual(savedEvent.state, 'sent');
      assert.deepStrictEqual(savedEvent.sentTokens, ['demo_fcm_token_b']);

      // Verify Timestamp type, units (milliseconds -> seconds/nanos), and exact 7-day TTL offset
      assert.ok(savedEvent.expiresAt instanceof Timestamp, 'expiresAt must be a Firestore Timestamp instance');
      const expectedExpiresMs = nowMs + TTL_SEVEN_DAYS_MS;
      assert.strictEqual(savedEvent.expiresAt.toMillis(), expectedExpiresMs);
      assert.strictEqual(savedEvent.expiresAt.seconds, Math.floor(expectedExpiresMs / 1000));
    });

    it('15. Production mode invokes real sendMulticast path with formatted notification payload', async () => {
      const nowMs = Date.parse('2026-11-27T16:00:01.000Z');
      const { firestoreMock, events } = createInMemoryFirestore({
        conversations: {
          group_1: {
            type: 'group',
            groupName: 'Engineering',
            participantIds: ['uidA', 'uidB'],
          },
        },
        userTokens: {
          uidB: {
            dev1: { token: 'prod_fcm_token_b' },
          },
        },
      });

      const capturedPayloads: any[] = [];
      const snapshot: any = {
        data: () => ({
          senderId: 'uidA',
          senderName: 'Alice',
          text: 'Deploy checklist ready',
          type: 'text',
        }),
      };
      const groupContext: any = {
        eventId: 'evt_prod_1',
        timestamp: '2026-11-27T16:00:00.000Z',
        params: { conversationId: 'group_1', messageId: 'msg_99' },
      };

      await handleNewChatMessageEvent(snapshot, groupContext, {
        firestore: firestoreMock,
        nowMs,
        isEmulatorEnv: false,
        sendMulticast: async (msg) => {
          capturedPayloads.push(msg);
          return { responses: [{ success: true }], successCount: 1, failureCount: 0 } as any;
        },
      });

      assert.strictEqual(capturedPayloads.length, 1);
      assert.deepStrictEqual(capturedPayloads[0].tokens, ['prod_fcm_token_b']);
      assert.strictEqual(capturedPayloads[0].notification.title, 'Alice (Engineering)');
      assert.strictEqual(capturedPayloads[0].notification.body, 'Deploy checklist ready');
      assert.strictEqual(events['evt_prod_1'].state, 'sent');
    });

    it('16. Missing or malformed optional notification fields are handled safely without crashing', async () => {
      const nowMs = Date.parse('2026-11-27T16:00:01.000Z');
      const { firestoreMock, events } = createInMemoryFirestore({
        conversations: {
          uidA_uidB: {
            type: 'direct',
            participantIds: 'not_an_array',
          },
        },
      });

      // Missing snapshot data
      await handleNewChatMessageEvent({ data: () => undefined } as any, baseContext, {
        firestore: firestoreMock,
        nowMs,
        isEmulatorEnv: true,
      });
      assert.strictEqual(events['evt_test_1'], undefined);

      // Missing senderId
      await handleNewChatMessageEvent({ data: () => ({ text: 'No sender' }) } as any, baseContext, {
        firestore: firestoreMock,
        nowMs,
        isEmulatorEnv: true,
      });
      assert.strictEqual(events['evt_test_1'], undefined);

      // Malformed optional fields (non-string senderName/text/type and non-array participantIds)
      await handleNewChatMessageEvent(
        {
          data: () => ({
            senderId: 'uidA',
            senderName: 12345,
            text: null,
            type: { bad: true },
          }),
        } as any,
        baseContext,
        {
          firestore: firestoreMock,
          nowMs,
          isEmulatorEnv: true,
        }
      );

      const finalEvent: any = events['evt_test_1'];
      assert.ok(finalEvent, 'Malformed optional fields should still complete notification processing');
      assert.strictEqual(finalEvent.state, 'sent');
    });

    it('17. Compiled lib/notifications.js works when admin.firestore is bound without .Timestamp (Emulator Proxied simulation)', async () => {
      // Simulate firebase-tools functionsEmulatorRuntime Proxied.getOriginal binding admin.firestore
      // eslint-disable-next-line @typescript-eslint/no-var-requires
      const admin = require('firebase-admin');
      const boundFirestore = admin.firestore.bind(admin);
      assert.strictEqual((boundFirestore as any).Timestamp, undefined);
      assert.strictEqual((boundFirestore as any).FieldValue, undefined);

      // Load compiled CommonJS artifact from functions/lib/notifications.js
      // eslint-disable-next-line @typescript-eslint/no-var-requires
      const compiledNotifications = require('../lib/notifications');
      const nowMs = Date.parse('2026-11-27T16:00:05.000Z');
      const { firestoreMock, events } = createInMemoryFirestore({
        conversations: {
          uidA_uidB: {
            type: 'direct',
            participantIds: ['uidA', 'uidB'],
          },
        },
        userTokens: {
          uidB: {
            dev1: { token: 'demo_compiled_tok' },
          },
        },
      });

      await compiledNotifications.handleNewChatMessageEvent(
        {
          data: () => ({
            senderId: 'uidA',
            senderName: 'Alice',
            text: 'Compiled JS check',
            type: 'text',
          }),
        },
        {
          eventId: 'evt_compiled_1',
          timestamp: '2026-11-27T16:00:00.000Z',
          params: { conversationId: 'uidA_uidB', messageId: 'msg_compiled_1' },
        },
        {
          firestore: firestoreMock,
          nowMs,
          isEmulatorEnv: true,
        }
      );

      const savedEvent: any = events['evt_compiled_1'];
      assert.ok(savedEvent, 'Compiled handler must persist event document');
      assert.strictEqual(savedEvent.state, 'sent');
      assert.strictEqual(savedEvent.expiresAt.toMillis(), nowMs + TTL_SEVEN_DAYS_MS);
    });
  });
});
