import * as functions from 'firebase-functions';
import * as admin from 'firebase-admin';
import { FieldValue, Timestamp } from 'firebase-admin/firestore';
import {
  FCM_MULTICAST_CHUNK_SIZE,
  LOCK_LEASE_MS,
  TokenEntry,
  chunkItems,
  evaluateEventLock,
  filterTokensForDispatch,
  isEventExpiredForRetry,
  isRetryableNotificationError,
  processMulticastResponses,
} from './notification_helpers';

export const TTL_SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;

export interface NewChatMessageDeps {
  firestore?: admin.firestore.Firestore;
  sendMulticast?: (
    message: admin.messaging.MulticastMessage
  ) => Promise<admin.messaging.BatchResponse>;
  nowMs?: number;
  isEmulatorEnv?: boolean;
}

export function isEmulatorRuntime(): boolean {
  return (
    process.env.FUNCTIONS_EMULATOR === 'true' ||
    Boolean(process.env.FIREBASE_EMULATOR_HUB) ||
    Boolean(process.env.GCLOUD_PROJECT?.startsWith('demo-'))
  );
}

export async function handleNewChatMessageEvent(
  snapshot: functions.firestore.QueryDocumentSnapshot,
  context: functions.EventContext,
  deps?: NewChatMessageDeps
): Promise<void> {
  const { conversationId, messageId } = context.params;
  const eventId = context.eventId;
  const messageData = snapshot.data();

  if (!messageData || typeof messageData !== 'object') {
    functions.logger.warn(`No message data found for ${messageId} in conversation ${conversationId}`);
    return;
  }

  const senderId = typeof messageData.senderId === 'string' ? messageData.senderId.trim() : '';
  if (!senderId) {
    functions.logger.warn(
      `Missing or invalid senderId for ${messageId} in conversation ${conversationId}. Skipping notification.`
    );
    return;
  }

  const firestore = deps?.firestore ?? admin.firestore();
  const eventRef = firestore.collection('_function_events').doc(eventId);
  const nowMs = deps?.nowMs ?? Date.now();
  const expiresAt = Timestamp.fromMillis(nowMs + TTL_SEVEN_DAYS_MS); // 7-day TTL

  // Guard against unbounded retry storm on terminal / stale events (> 10 minutes)
  const parsedContextMs = context.timestamp ? Date.parse(context.timestamp) : NaN;
  const eventTimeMs = Number.isFinite(parsedContextMs) ? parsedContextMs : nowMs;
  if (isEventExpiredForRetry(eventTimeMs, nowMs)) {
    functions.logger.warn(
      `Event ${eventId} exceeded max retry window (${nowMs - eventTimeMs}ms). Marking terminal and aborting.`
    );
    await eventRef.set(
      {
        state: 'failed',
        error: `Terminal failure: exceeded max retry window of 10 minutes`,
        terminal: true,
        updatedAt: FieldValue.serverTimestamp(),
        expiresAt,
      },
      { merge: true }
    );
    return;
  }

  // 1. Concurrency Guard & Lock Lease
  let previouslySentTokens: string[] = [];
  let previouslyFailedTokens: string[] = [];

  const lockAcquired = await firestore.runTransaction(async (transaction) => {
    const eventDoc = await transaction.get(eventRef);
    const evalResult = evaluateEventLock(eventDoc.data(), nowMs, LOCK_LEASE_MS);

    if (!evalResult.canProcess) {
      if (evalResult.reason === 'already_sent') {
        functions.logger.info(`Event ${eventId} already completed. Skipping.`);
      } else {
        functions.logger.info(`Event ${eventId} is currently locked by another invocation.`);
      }
      return false;
    }

    previouslySentTokens = evalResult.previouslySentTokens;
    previouslyFailedTokens = evalResult.permanentlyFailedTokens;

    if (eventDoc.exists) {
      transaction.update(eventRef, {
        state: 'processing',
        lockedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    } else {
      transaction.set(eventRef, {
        type: 'onNewChatMessage',
        state: 'processing',
        conversationId,
        messageId,
        lockedAt: FieldValue.serverTimestamp(),
        sentTokens: [],
        failedTokens: [],
        updatedAt: FieldValue.serverTimestamp(),
        expiresAt,
      });
    }

    return true;
  });

  if (!lockAcquired) {
    return;
  }

  const senderName =
    typeof messageData.senderName === 'string' && messageData.senderName.trim().length > 0
      ? messageData.senderName.trim()
      : 'Someone';
  const text = typeof messageData.text === 'string' ? messageData.text : '';
  const messageType = typeof messageData.type === 'string' ? messageData.type : 'text';

  try {
    // 2. Fetch conversation metadata to resolve participants
    const conversationDoc = await firestore.collection('conversations').doc(conversationId).get();
    if (!conversationDoc.exists) {
      functions.logger.warn(`Parent conversation ${conversationId} not found.`);
      await eventRef.update({
        state: 'sent',
        updatedAt: FieldValue.serverTimestamp(),
      });
      return;
    }

    const conversationData = conversationDoc.data() || {};
    const participantIds: string[] = Array.isArray(conversationData.participantIds)
      ? conversationData.participantIds.filter((uid): uid is string => typeof uid === 'string')
      : [];
    const isGroup = conversationData.type === 'group';
    const groupName =
      typeof conversationData.groupName === 'string' && conversationData.groupName.trim().length > 0
        ? conversationData.groupName.trim()
        : 'Group Chat';

    // Exclude sender
    const recipientIds = participantIds.filter((uid) => uid !== senderId);
    if (recipientIds.length === 0) {
      functions.logger.info(`No other recipients for conversation ${conversationId}.`);
      await eventRef.update({
        state: 'sent',
        updatedAt: FieldValue.serverTimestamp(),
      });
      return;
    }

    // 3. Collect recipient FCM tokens and deduplicate
    const tokenMap = new Map<string, TokenEntry>();

    for (const recipientId of recipientIds) {
      const tokensSnapshot = await firestore
        .collection('users')
        .doc(recipientId)
        .collection('fcmTokens')
        .get();

      tokensSnapshot.forEach((doc) => {
        const data = doc.data();
        if (data && typeof data.token === 'string' && data.token.trim().length > 0) {
          const token = data.token.trim();
          if (!tokenMap.has(token)) {
            tokenMap.set(token, {
              token,
              userId: recipientId,
              docRef: doc.ref,
            });
          }
        }
      });
    }

    const allTokens = Array.from(tokenMap.values());
    const tokensToSend = filterTokensForDispatch(allTokens, previouslySentTokens, previouslyFailedTokens);

    if (tokensToSend.length === 0) {
      functions.logger.info(`All tokens already delivered or permanently failed for message ${messageId}.`);
      await eventRef.update({
        state: 'sent',
        updatedAt: FieldValue.serverTimestamp(),
      });
      return;
    }

    // 4. Construct payload
    const title = isGroup ? `${senderName} (${groupName})` : senderName;
    let bodyPreview = text;
    if (messageType === 'image') {
      bodyPreview = '📷 Sent an image';
    } else if (messageType === 'file') {
      bodyPreview = '📎 Sent an attachment';
    }

    if (bodyPreview.length > 100) {
      bodyPreview = `${bodyPreview.substring(0, 97)}...`;
    }

    // 5. Chunk tokens into batches of <= 500 for FCM Multicast
    const chunks = chunkItems(tokensToSend, FCM_MULTICAST_CHUNK_SIZE);
    const currentSentTokens = [...previouslySentTokens];
    const currentFailedTokens = [...previouslyFailedTokens];
    const allInvalidDocRefs: admin.firestore.DocumentReference[] = [];
    const allTransientErrors: { token: string; code: string; message: string }[] = [];
    const useMockDelivery = deps?.isEmulatorEnv ?? isEmulatorRuntime();

    for (const chunk of chunks) {
      const chunkTokens = chunk.map((entry) => entry.token);
      const multicastMessage: admin.messaging.MulticastMessage = {
        tokens: chunkTokens,
        notification: {
          title,
          body: bodyPreview,
        },
        data: {
          conversationId,
          messageId,
          click_action: 'FLUTTER_NOTIFICATION_CLICK',
        },
        android: {
          priority: 'high',
          notification: {
            channelId: 'chat_messages_channel',
            sound: 'default',
          },
        },
        apns: {
          payload: {
            aps: {
              sound: 'default',
              badge: 1,
            },
          },
        },
      };

      let response: admin.messaging.BatchResponse;
      if (useMockDelivery) {
        functions.logger.info(
          `[Emulator] Skipping real external FCM delivery for ${chunkTokens.length} token(s) in local demo mode.`
        );
        response = {
          responses: chunk.map(() => ({ success: true })),
          successCount: chunk.length,
          failureCount: 0,
        };
      } else {
        response = deps?.sendMulticast
          ? await deps.sendMulticast(multicastMessage)
          : await admin.messaging().sendEachForMulticast(multicastMessage);
      }
      const chunkResults = processMulticastResponses(chunk, response.responses);

      currentSentTokens.push(...chunkResults.newlySentTokens);
      currentFailedTokens.push(...chunkResults.newlyPermanentlyFailedTokens);
      allInvalidDocRefs.push(...chunkResults.invalidDocRefsToDelete);
      allTransientErrors.push(...chunkResults.transientFailures);

      // Persist successful delivery progress and renew lock lease heartbeat
      await eventRef.update({
        sentTokens: currentSentTokens,
        failedTokens: currentFailedTokens,
        lockedAt: FieldValue.serverTimestamp(),
        updatedAt: FieldValue.serverTimestamp(),
      });
    }

    // 6. Prune invalid / unregistered tokens from Firestore
    if (allInvalidDocRefs.length > 0) {
      const deletePromises = allInvalidDocRefs.map((ref) => ref.delete());
      const results = await Promise.allSettled(deletePromises);
      const successfulDeletes = results.filter((r) => r.status === 'fulfilled').length;
      functions.logger.info(`Pruned ${successfulDeletes}/${allInvalidDocRefs.length} invalid/unregistered FCM tokens.`);
    }

    // 7. Check if any retryable transient delivery failures occurred
    if (allTransientErrors.length > 0) {
      const errorSummary = `Transient FCM delivery failure for ${allTransientErrors.length} token(s): ${allTransientErrors.map((e) => e.code).join(', ')}`;
      functions.logger.warn(errorSummary);

      // Mark event as failed so retries can resume, and rethrow to trigger Cloud Functions retry
      await eventRef.update({
        state: 'failed',
        error: errorSummary,
        updatedAt: FieldValue.serverTimestamp(),
      });

      throw new Error(errorSummary);
    }

    // 8. Mark event as completely sent
    await eventRef.update({
      state: 'sent',
      sentTokens: currentSentTokens,
      failedTokens: currentFailedTokens,
      updatedAt: FieldValue.serverTimestamp(),
    });

    functions.logger.info(`Push notifications successfully processed for message ${messageId}. Sent to ${currentSentTokens.length} tokens.`);
  } catch (err: any) {
    functions.logger.error(`Error processing push notification for event ${eventId}:`, err);

    await eventRef.update({
      state: 'failed',
      error: err?.message || String(err),
      updatedAt: FieldValue.serverTimestamp(),
    });

    if (isRetryableNotificationError(err)) {
      throw err;
    } else {
      functions.logger.warn(`Terminal non-retryable error for event ${eventId}. Not retrying: ${err?.message}`);
    }
  }
}

export const onNewChatMessage = functions
  .runWith({ failurePolicy: true, timeoutSeconds: 120, memory: '256MB' })
  .firestore.document('conversations/{conversationId}/messages/{messageId}')
  .onCreate((snapshot, context) => handleNewChatMessageEvent(snapshot, context));
