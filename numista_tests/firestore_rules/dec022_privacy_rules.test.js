/**
 * dec022_privacy_rules.test.js
 * P5-style Firestore Rules Emulator tests (allowed + denied) for DEC-022:
 *   1. public_wishlists/{token} (create denied, list/delete owner-only, update hasOnly reserved fields)
 *   2. family_groups/{familyGroupId} (owner/member read, owner write, non-member denied)
 *   3. estate_reports/{token} & access_logs/{logId} (owner/member read, arbitrary signed-in denied, write denied)
 */

const { initializeTestEnvironment, assertFails, assertSucceeds } = require("@firebase/rules-unit-testing");
const { doc, setDoc, updateDoc, deleteDoc, getDoc, getDocs, collection, query, where } = require("firebase/firestore");
const fs = require("fs");
const path = require("path");

const PROJECT_ID = "studio-9101802118-8c9a8";
const RULES_PATH = path.resolve(__dirname, "../../numista_mobile/firestore.rules");

let testEnv;
let ownerCtx;
let memberCtx;
let strangerCtx;
let unauthCtx;

beforeAll(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: fs.readFileSync(RULES_PATH, "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
  ownerCtx = testEnv.authenticatedContext("uid_owner", { email: "owner@numista.ai" });
  memberCtx = testEnv.authenticatedContext("uid_member", { email: "member@numista.ai" });
  strangerCtx = testEnv.authenticatedContext("uid_stranger", { email: "stranger@numista.ai" });
  unauthCtx = testEnv.unauthenticatedContext();
});

afterAll(async () => {
  await testEnv.cleanup();
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

async function seedDoc(docPath, data) {
  await testEnv.withSecurityRulesDisabled(async (adminCtx) => {
    await setDoc(doc(adminCtx.firestore(), docPath), data);
  });
}

describe("DEC-022 Item 2: public_wishlists/{token}", () => {
  const tokenPath = "public_wishlists/wl_tok_1";

  beforeEach(async () => {
    await seedDoc(tokenPath, {
      token: "wl_tok_1",
      owner_uid: "uid_owner",
      owner_alias: "Collector",
      items: [{ title: "1921 Morgan Dollar" }],
      reserved_items: [],
      reservation_details: {},
    });
  });

  test("ALLOW: unauthenticated get by token succeeds", async () => {
    await assertSucceeds(getDoc(doc(unauthCtx.firestore(), tokenPath)));
  });

  test("ALLOW: owner list (matching owner_uid) and delete succeed", async () => {
    const db = ownerCtx.firestore();
    await assertSucceeds(
      getDocs(query(collection(db, "public_wishlists"), where("owner_uid", "==", "uid_owner")))
    );
    await assertSucceeds(deleteDoc(doc(db, tokenPath)));
  });

  test("ALLOW: unauthenticated update touching ONLY reserved_items & reservation_details succeeds", async () => {
    await assertSucceeds(
      updateDoc(doc(unauthCtx.firestore(), tokenPath), {
        reserved_items: [0],
        reservation_details: { "0": { reserved_by: "Family Member" } },
      })
    );
  });

  test("DENY: unauthenticated or non-owner list query fails", async () => {
    await assertFails(getDocs(collection(unauthCtx.firestore(), "public_wishlists")));
    await assertFails(
      getDocs(query(collection(strangerCtx.firestore(), "public_wishlists"), where("owner_uid", "==", "uid_owner")))
    );
  });

  test("DENY: client create (even signed-in owner) fails", async () => {
    await assertFails(
      setDoc(doc(ownerCtx.firestore(), "public_wishlists/wl_new"), {
        token: "wl_new",
        owner_uid: "uid_owner",
      })
    );
  });

  test("DENY: update touching items, owner_alias, or injecting owner_email fails", async () => {
    const db = unauthCtx.firestore();
    await assertFails(
      updateDoc(doc(db, tokenPath), {
        reserved_items: [0],
        owner_email: "leaked@numista.ai",
      })
    );
    await assertFails(
      updateDoc(doc(db, tokenPath), {
        items: [{ title: "Tampered" }],
      })
    );
  });

  test("DENY: non-owner delete fails", async () => {
    await assertFails(deleteDoc(doc(strangerCtx.firestore(), tokenPath)));
  });
});

describe("DEC-022 Item 3: family_groups/{familyGroupId}", () => {
  test("ALLOW: owner_uid, legacy primary_owner_uid, and listed member can read; owners can write", async () => {
    await seedDoc("family_groups/fg_new", {
      owner_uid: "uid_owner",
      members: ["uid_member"],
    });
    await seedDoc("family_groups/fg_legacy", {
      primary_owner_uid: "uid_owner",
      members: ["uid_member"],
    });

    await assertSucceeds(getDoc(doc(ownerCtx.firestore(), "family_groups/fg_new")));
    await assertSucceeds(getDoc(doc(memberCtx.firestore(), "family_groups/fg_new")));
    await assertSucceeds(getDoc(doc(ownerCtx.firestore(), "family_groups/fg_legacy")));
    await assertSucceeds(getDoc(doc(memberCtx.firestore(), "family_groups/fg_legacy")));
    await assertSucceeds(updateDoc(doc(ownerCtx.firestore(), "family_groups/fg_new"), { label: "Updated" }));
    await assertSucceeds(updateDoc(doc(ownerCtx.firestore(), "family_groups/fg_legacy"), { label: "Updated" }));
  });

  test("DENY: unauthenticated read, signed-in stranger read/list, and member write fail", async () => {
    await seedDoc("family_groups/fg_new", {
      owner_uid: "uid_owner",
      members: ["uid_member"],
    });

    await assertFails(getDoc(doc(unauthCtx.firestore(), "family_groups/fg_new")));
    await assertFails(getDoc(doc(strangerCtx.firestore(), "family_groups/fg_new")));
    await assertFails(getDocs(collection(strangerCtx.firestore(), "family_groups")));
    await assertFails(updateDoc(doc(memberCtx.firestore(), "family_groups/fg_new"), { owner_uid: "uid_member" }));
  });
});

describe("DEC-022 Item 3: estate_reports/{token}", () => {
  beforeEach(async () => {
    await seedDoc("estate_reports/er_tok_1", {
      owner_uid: "uid_owner",
      members: ["uid_member"],
      status: "active",
    });
    await seedDoc("estate_reports/er_tok_1/access_logs/log1", {
      ip_address: "127.0.0.1",
    });
  });

  test("ALLOW: owner_uid and listed member can read estate_reports/{token}", async () => {
    await assertSucceeds(getDoc(doc(ownerCtx.firestore(), "estate_reports/er_tok_1")));
    await assertSucceeds(getDoc(doc(memberCtx.firestore(), "estate_reports/er_tok_1")));
  });

  test("DENY: arbitrary signed-in user with email, unauth user, client writes, and access_logs access fail", async () => {
    await assertFails(getDoc(doc(unauthCtx.firestore(), "estate_reports/er_tok_1")));
    await assertFails(getDoc(doc(strangerCtx.firestore(), "estate_reports/er_tok_1")));
    await assertFails(getDocs(collection(strangerCtx.firestore(), "estate_reports")));
    await assertFails(updateDoc(doc(ownerCtx.firestore(), "estate_reports/er_tok_1"), { status: "revoked" }));
    await assertFails(getDoc(doc(ownerCtx.firestore(), "estate_reports/er_tok_1/access_logs/log1")));
    await assertFails(setDoc(doc(ownerCtx.firestore(), "estate_reports/er_tok_1/access_logs/log2"), { ok: true }));
  });
});
