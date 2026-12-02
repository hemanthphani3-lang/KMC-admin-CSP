import { expect, test } from "@playwright/test";

test.describe("KMC Admin Portal Security & Entry", () => {
  test("never exposes public admin registration on login screen", async ({ page }) => {
    await page.goto("/");
    const content = await page.content();
    expect(content).not.toContain("SUPABASE_SERVICE_ROLE_KEY");
    // Either renders sign-in or configuration required notice; never offers admin self-signup
    const signUpLinks = page.getByRole("button", { name: /create admin account|sign up/i });
    await expect(signUpLinks).toHaveCount(0);
  });
});
