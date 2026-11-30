/**
 * dec022_storage_rules.test.js
 * P5-style Cloud Storage Rules Emulator tests (allowed + denied) for DEC-022 Item 6 (F-K):
 *   - /users/{email}/** : case-insensitive owner read ALLOWED; non-owner read DENIED; all client writes DENIED
 *   - /support_screenshots/{ticketId}/{filename} : <5 MB image upload ALLOWED for auth; read/oversize/non-image DENIED
 *   - /reference/** and default paths : all client reads/writes DENIED
 */

const { initializeTestEnvironment, assertFails, assertSucceeds } = require("@firebase/rules-unit-testing");
const { ref, uploadString, uploadBytes, getBytes } = require("firebase/storage");
const fs = require("fs");
const path = require("path");

const PROJECT_ID = "studio-9101802118-8c9a8";
const STORAGE_RULES_PATH = path.resolve(__dirname, "../../numista_mobile/storage.rules");

let testEnv;
let ownerCtx;
let ownerMixedCaseCtx;
let strangerCtx;
let unauthCtx;

beforeAll(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    storage: {
      rules: fs.readFileSync(STORAGE_RULES_PATH, "utf8"),
      host: "127.0.0.1",
      port: 9199,
    },
  });
  ownerCtx = testEnv.authenticatedContext("uid_owner", { email: "collector@example.com" });
  ownerMixedCaseCtx = testEnv.authenticatedContext("uid_owner_case", { email: "Collector@Example.com" });
  strangerCtx = testEnv.authenticatedContext("uid_other", { email: "other@example.com" });
  unauthCtx = testEnv.unauthenticatedContext();
});

afterAll(async () => {
  await testEnv.cleanup();
});

describe("DEC-022 Item 6 (F-K): Cloud Storage Rules", () => {
  test("ALLOW: owner read on /users/{email}/** (including case-insensitive email match)", async () => {
    await testEnv.withSecurityRulesDisabled(async (adminCtx) => {
      const s = adminCtx.storage();
      await uploadBytes(
        ref(s, "users/collector@example.com/coins/c1/owner_photo.jpg"),
        new Uint8Array([0xff, 0xd8, 0xff]),
        { contentType: "image/jpeg" }
      );
    });

    await assertSucceeds(
      getBytes(ref(ownerCtx.storage(), "users/collector@example.com/coins/c1/owner_photo.jpg"))
    );
    await assertSucceeds(
      getBytes(ref(ownerMixedCaseCtx.storage(), "users/collector@example.com/coins/c1/owner_photo.jpg"))
    );
  });

  test("DENY: unauthenticated read, stranger read, and direct client write on /users/{email}/**", async () => {
    await assertFails(
      getBytes(ref(unauthCtx.storage(), "users/collector@example.com/coins/c1/owner_photo.jpg"))
    );
    await assertFails(
      getBytes(ref(strangerCtx.storage(), "users/collector@example.com/coins/c1/owner_photo.jpg"))
    );
    // Direct client write MUST be blocked so all uploads pass through server-side EXIF-stripping POST /api/photos/upload
    await assertFails(
      uploadBytes(
        ref(ownerCtx.storage(), "users/collector@example.com/coins/c1/raw.jpg"),
        new Uint8Array([0xff, 0xd8, 0xff]),
        { contentType: "image/jpeg" }
      )
    );
  });

  test("ALLOW/DENY: support_screenshots/<ticketId>/<filename> enforces auth, <5 MB, image-only, write-only", async () => {
    const okRef = ref(ownerCtx.storage(), "support_screenshots/ticket_1/shot.png");
    await assertSucceeds(
      uploadBytes(okRef, new Uint8Array([0x89, 0x50, 0x4e, 0x47]), { contentType: "image/png" })
    );

    // Read denied even by uploader
    await assertFails(getBytes(okRef));

    // Unauthenticated write denied
    await assertFails(
      uploadString(
        ref(unauthCtx.storage(), "support_screenshots/ticket_1/unauth.png"),
        "abc",
        "raw",
        { contentType: "image/png" }
      )
    );

    // Non-image contentType denied
    await assertFails(
      uploadBytes(
        ref(ownerCtx.storage(), "support_screenshots/ticket_1/doc.pdf"),
        new Uint8Array([0x25, 0x50, 0x44, 0x46]),
        { contentType: "application/pdf" }
      )
    );

    // Oversized >= 5 MB denied
    const fiveMb = new Uint8Array(5 * 1024 * 1024);
    await assertFails(
      uploadBytes(
        ref(ownerCtx.storage(), "support_screenshots/ticket_1/huge.png"),
        fiveMb,
        { contentType: "image/png" }
      )
    );
  });

  test("DENY: client read/write on /reference/** and unknown paths fail", async () => {
    await assertFails(
      uploadBytes(
        ref(ownerCtx.storage(), "reference/morgan-dollar/1881.jpg"),
        new Uint8Array([0xff, 0xd8, 0xff]),
        { contentType: "image/jpeg" }
      )
    );
    await assertFails(getBytes(ref(ownerCtx.storage(), "reference/morgan-dollar/1881.jpg")));
    await assertFails(getBytes(ref(ownerCtx.storage(), "unknown_root/secret.txt")));
  });
});
