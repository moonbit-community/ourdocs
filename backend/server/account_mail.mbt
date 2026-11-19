///|
priv enum AccountMailTransport {
  Disabled
  File(String)
  Smtp(@mail_transport.SmtpConfig, String)
}

///|
fn account_mail_transport(db_path : String) -> AccountMailTransport raise {
  let mode = @env.get_env_var("OURDOCS_MAIL_TRANSPORT").unwrap_or(
    if @env.get_env_var("OURDOCS_PREVIEW") == Some("1") {
      "file"
    } else {
      "disabled"
    },
  )
  match mode {
    "disabled" => Disabled
    "file" =>
      File(@env.get_env_var("OURDOCS_MAIL_DIR").unwrap_or(db_path + ".mail"))
    "smtp" => {
      let host = @env.get_env_var("OURDOCS_SMTP_HOST").unwrap_or("")
      let from = @env.get_env_var("OURDOCS_MAIL_FROM").unwrap_or("")
      if host.is_empty() || !@store.valid_email(from) {
        fail("SMTP host and a valid mail sender are required.")
      }
      let security = match
        @env.get_env_var("OURDOCS_SMTP_SECURITY").unwrap_or("starttls") {
        "starttls" => @mail_transport.SmtpSecurity::StartTls
        "tls" => @mail_transport.Tls
        "plain" if host == "127.0.0.1" || host == "localhost" =>
          @mail_transport.Plain
        _ => fail("SMTP requires TLS or STARTTLS outside loopback.")
      }
      let user = @env.get_env_var("OURDOCS_SMTP_USERNAME").unwrap_or("")
      let password = @env.get_env_var("OURDOCS_SMTP_PASSWORD").unwrap_or("")
      let auth = if user.is_empty() {
        @mail_transport.SmtpAuth::None
      } else {
        @mail_transport.Plain(user, password)
      }
      let port = @string.parse_int(
        @env.get_env_var("OURDOCS_SMTP_PORT").unwrap_or("587"),
      )
      if port < 1 || port > 65535 {
        fail("SMTP port is invalid.")
      }
      Smtp(
        @mail_transport.SmtpConfig::new(
          host,
          port,
          security~,
          auth~,
          timeouts=@mail_transport.SmtpTimeouts::new(
            connect_ms=10000,
            command_ms=10000,
            data_ms=30000,
          ),
        ),
        from,
      )
    }
    _ => fail("OURDOCS_MAIL_TRANSPORT must be disabled, file, or smtp.")
  }
}

///|
async fn deliver_account_mail(
  transport : AccountMailTransport,
  mail : @store.AccountMail,
) -> Unit {
  match transport {
    Disabled => fail("Mail delivery is disabled.")
    File(directory) => {
      @fs.mkdir(directory, recursive=true) catch {
        _ => ()
      }
      @fs.write_file(
        directory + "/" + mail.id + ".eml",
        "To: \{mail.recipient}\nSubject: \{mail.subject}\n\n\{mail.body}",
        create_mode=CreateOrTruncate,
      )
    }
    Smtp(config, from) => {
      let sender = @mail_core.Mailbox::address_only(from).unwrap()
      let recipient = @mail_core.Mailbox::address_only(mail.recipient).unwrap()
      let message = @mail_core.Message::new(
        sender,
        [recipient],
        [],
        [],
        mail.subject,
        @mail_core.Body::plain_text(mail.body),
        [],
      ).unwrap()
      let envelope = @mail_core.Envelope::new(sender, [recipient]).unwrap()
      let smtp = @mail_transport.SmtpTransport::new(config)
      defer smtp.close()
      let result = smtp.send_message(envelope, message)
      if !result.rejected.is_empty() || result.accepted.is_empty() {
        fail("Mail recipient rejected.")
      }
    }
  }
}

///|
async fn account_mail_worker(
  db : @store.Store,
  transport : AccountMailTransport,
  origin : String,
) -> Unit {
  while true {
    let message = db.next_account_mail(origin~) catch { _ => None }
    if message is Some(message) {
      let success = try {
        deliver_account_mail(transport, message)
        true
      } catch {
        _ => false
      }
      db.complete_account_mail(message.id, success) catch {
        _ => ()
      }
    } else {
      @async.sleep(1000)
    }
  }
}
