///|
fn Store::seed_for_test(
  self : Store,
  rich_documents~ : Bool = false,
) -> Unit raise {
  // Database and document tests need accounts that can sign in, not a costly
  // password hash on every fresh database. Account tests still use Store::seed.
  self.seed_with_password_hasher(
    fn(password) raise {
      guard @env.rand(@bcrypt.salt_length) is Some(salt) else {
        abort("secure randomness unavailable")
      }
      @bcrypt.hash(password=@utf8.encode(password), salt~, cost=4)
    },
    rich_documents~,
  )
}
