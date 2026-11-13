///|
fn main raise {
  let db = @store.Store::open(
    @env.get_env_var("OURDOCS_DB").unwrap_or("../.preview/ourdocs.sqlite"),
  )
  defer db.close()
  db.seed(rich_documents=true)
  println("Preview data ready: alice / bob / charlie — Ourdocs123!")
}
