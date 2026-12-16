"""Run only on a disposable mail stack with the example.test fixture accounts."""
import email.message
import email.policy
import imaplib
import os
import smtplib
import ssl
import sys
import time
import uuid

ctx = ssl.create_default_context(cafile="/ca.pem")
# Test certificates include the Compose DNS names mail and dovecot.
one, two = "one@example.test", "two@second.test"
password = os.environ["TEST_MAIL_PASSWORD"]
token = os.environ["TEST_MAIL_ID"]


def deliver(port, recipient, label):
    with smtplib.SMTP("mail", port, timeout=30) as smtp:
        if port != 25:
            smtp.starttls(context=ctx)
        sender = "no-reply@example.test" if port == 25 else "visitor@outside.test"
        msg = email.message.EmailMessage()
        msg["From"], msg["To"], msg["Subject"] = sender, recipient, token + label
        msg["Message-ID"] = "<" + str(uuid.uuid4()) + "@outside.test>"
        msg.set_content("Mail Center acceptance fixture")
        assert smtp.sendmail(sender, [recipient], msg.as_bytes(policy=email.policy.SMTP)) == {}


def find(address, label):
    with imaplib.IMAP4_SSL("dovecot", ssl_context=ctx, timeout=15) as client:
        client.login(address, password)
        assert client.select("INBOX")[0] == "OK"
        status, rows = client.search(None, "SUBJECT", token + label)
        assert status == "OK"
        return rows[0].split()


if "verify" not in sys.argv:
    with smtplib.SMTP("mail", 2525, timeout=30) as smtp:
        smtp.starttls(context=ctx)
        for address, expected in [("unknown@example.test", 550), ("x@remote.test", 554)]:
            smtp.mail("visitor@outside.test")
            assert smtp.rcpt(address)[0] == expected
            smtp.rset()
    with smtplib.SMTP("mail", 587, timeout=30) as smtp:
        smtp.starttls(context=ctx)
        smtp.login(one, password)
        smtp.mail(two)
        assert smtp.rcpt(one)[0] == 553
        smtp.rset()
        smtp.mail(one)
        assert smtp.rcpt(two)[0] == 250
    deliver(2525, one, "first")
    deliver(2525, two, "second")
    deliver(25, one, "transaction")
    deliver(2525, "help@example.test", "alias")
    deliver(2525, "copy@example.test", "forward")
    for _ in range(20):
        if find(two, "forward") and find(one, "alias"):
            break
        time.sleep(1)

for dest, labels in [(one, ["first", "transaction", "alias"]), (two, ["second", "forward"])]:
    for label in labels:
        assert len(find(dest, label)) == 1, label
        assert not find(two if dest == one else one, label), label
print("Mailbox delivery, forwarding, aliases and isolation verified")
with imaplib.IMAP4_SSL("dovecot", ssl_context=ctx, timeout=15) as client:
    client.login(one, password)
    status, response = client.append("INBOX", None, None, b"Subject: quota\r\n\r\n" + b"x" * 5100000)
    assert status == "NO" and b"quota" in response[0].lower(), (status, response)
print("Oversized append rejected by mailbox quota")
