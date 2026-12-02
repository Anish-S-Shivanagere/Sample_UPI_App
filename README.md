# Sample UPI App

A small Flask and PostgreSQL UPI demo. Users can view their bank accounts, check balances and transaction history, and send money to another user.

## Features

- Each sample user is assigned 1–4 random bank accounts from SBI, HDFC Bank, ICICI Bank, and Axis Bank.
- Each account starts with a random balance from ₹5,000 to ₹1,50,000.
- Payments go to the recipient's default account, defined as the account with the lowest account ID.
- Each account can send up to ₹50,000 per database day. Incoming transfers do not have a daily limit.
- PostgreSQL records both sides of a transfer in the transaction log. The transfer function rolls back the debit if the credit fails.
- The account screen shows the current balance, outgoing allowance remaining today, and recent transactions.

## Requirements

- Python 3.9 or newer
- PostgreSQL
- pgAdmin (optional, for running and inspecting SQL)

## Setup

1. Create an empty PostgreSQL database named `sample_upi`.
2. In pgAdmin, connect to `sample_upi`, open its Query Tool, and run [`schema.sql`](schema.sql). This creates and seeds the tables, triggers, and `transfer_money()` function. Running it again resets the sample data.
3. Install the Python dependencies:

   ```powershell
   python -m pip install -r requirements.txt
   ```

4. Set the PostgreSQL connection variables in PowerShell. Adjust these values for your database:

   ```powershell
   $env:DB_HOST = "localhost"
   $env:DB_PORT = "5432"
   $env:DB_NAME = "sample_upi"
   $env:DB_USER = "postgres"
   $env:DB_PASSWORD = "your_postgres_password"
   ```

5. Start the app:

   ```powershell
   python app.py
   ```

6. Open <http://localhost:5000> in your browser.

The database password is read from `DB_PASSWORD`; set it in your shell and do not commit it to the repository.

## Project files

| File | Purpose |
| --- | --- |
| `app.py` | Flask server and JSON API for users, accounts, balances, history, and transfers |
| `index.html` | Browser interface |
| `schema.sql` | PostgreSQL tables, triggers, transfer function, and sample data |
| `sqlcommands.txt` | Table schemas and example SQL operations |
| `requirements.txt` | Python package dependencies |

## Useful SQL

To inspect recent transactions in pgAdmin:

```sql
SELECT * FROM log ORDER BY log_id DESC LIMIT 20;
```

For more examples, see [`sqlcommands.txt`](sqlcommands.txt).
