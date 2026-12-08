import os
from decimal import Decimal, InvalidOperation

import psycopg2
from flask import Flask, jsonify, request, send_from_directory

# ---- edit these (or set environment variables) to match your pgAdmin / PostgreSQL setup ----
DB = dict(
    host=os.getenv("DB_HOST", "localhost"),
    port=os.getenv("DB_PORT", "5432"),
    dbname=os.getenv("DB_NAME", "sample_upi"),
    user=os.getenv("DB_USER", "postgres"),
    password=os.getenv("DB_PASSWORD", "1938576"),
)

app = Flask(__name__)


def run(sql, args=()):
    """Run one query in its own transaction; commits on success, rolls back on error."""
    conn = psycopg2.connect(**DB)
    try:
        with conn, conn.cursor() as cur:
            cur.execute(sql, args)
            return cur.fetchall() if cur.description else []
    finally:
        conn.close()


@app.get("/")
def home():
    return send_from_directory(os.path.dirname(os.path.abspath(__file__)), "index.html")


@app.get("/api/users")
def users():
    rows = run(
        """SELECT u.user_id, u.name, account_count.account_count, b.bank_name
           FROM users u
           LEFT JOIN LATERAL (
               SELECT COUNT(*)::int AS account_count
               FROM bank WHERE user_id = u.user_id
           ) account_count ON TRUE
           LEFT JOIN LATERAL (
               SELECT bank_name FROM bank
               WHERE user_id = u.user_id
               ORDER BY bank_id LIMIT 1
           ) b ON TRUE
           ORDER BY u.user_id"""
    )
    return jsonify([
        {"user_id": r[0], "name": r[1], "account_count": r[2], "default_bank": r[3]}
        for r in rows
    ])


@app.get("/api/users/<int:user_id>/banks")
def banks(user_id):
    rows = run("SELECT bank_id, bank_name FROM bank WHERE user_id = %s ORDER BY bank_id", (user_id,))
    return jsonify([{"bank_id": r[0], "bank_name": r[1]} for r in rows])


@app.get("/api/balance/<int:bank_id>")
def balance(bank_id):
    rows = run(
        """SELECT b.balance_amt,
                  GREATEST(0, 50000 - COALESCE((
                      SELECT SUM(l.amount) FROM log l
                      WHERE l.bank_id = b.bank_id AND l.txn_type = 'PAY'
                        AND l.txn_time::date = CURRENT_DATE
                  ), 0))
           FROM balance b WHERE b.bank_id = %s""",
        (bank_id,),
    )
    if not rows:
        return jsonify(error="Account not found"), 404
    return jsonify(balance=float(rows[0][0]), outgoing_remaining=float(rows[0][1]))


@app.get("/api/log/<int:bank_id>")
def history(bank_id):
    rows = run(
        """SELECT l.txn_type, l.amount, to_char(l.txn_time, 'DD Mon, HH12:MI AM'), u.name, b.bank_name
           FROM log l
           LEFT JOIN bank b  ON b.bank_id = l.peer_bank_id
           LEFT JOIN users u ON u.user_id = b.user_id
           WHERE l.bank_id = %s ORDER BY l.log_id DESC LIMIT 8""",
        (bank_id,),
    )
    return jsonify([{"type": r[0], "amount": float(r[1]), "time": r[2], "peer": r[3], "peer_bank": r[4]} for r in rows])


@app.post("/api/transfer")
def transfer():
    d = request.get_json(force=True)
    try:
        from_bank = int(d["from_bank"])
        to_user = int(d["to_user"])
        amount = Decimal(str(d["amount"])).quantize(Decimal("0.01"))
    except (KeyError, ValueError, InvalidOperation):
        return jsonify(error="Enter a valid amount"), 400
    try:
        # all the rules (balance check, daily limit, debit + credit) live in PostgreSQL
        rows = run("SELECT transfer_money(%s, %s, %s)", (from_bank, to_user, amount))
    except psycopg2.Error as e:
        return jsonify(error=(e.diag.message_primary or str(e))), 400
    remaining = run(
        """SELECT GREATEST(0, 50000 - COALESCE((
                   SELECT SUM(amount) FROM log
                   WHERE bank_id = %s AND txn_type = 'PAY'
                     AND txn_time::date = CURRENT_DATE
               ), 0))""",
        (from_bank,),
    )[0][0]
    return jsonify(balance=float(rows[0][0]), outgoing_remaining=float(remaining))


if __name__ == "__main__":
    app.run(debug=True, port=5000)
