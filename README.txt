Sample UPI - DBMS project

Setup
1. In pgAdmin, create an empty database named sample_upi.
2. Open its Query Tool, run schema.sql, then save the file. Running schema.sql again resets all sample data.
3. In app.py, edit the DB block or set DB_HOST, DB_PORT, DB_NAME, DB_USER, and DB_PASSWORD for your PostgreSQL setup.
4. Install the Python packages with: pip install -r requirements.txt
5. Start the app with: python app.py
6. Open http://localhost:5000

Account and payment rules
- Each user is randomly assigned 1 to 4 distinct bank accounts from SBI, HDFC Bank, ICICI Bank, and Axis Bank.
- Each account starts with a random balance from ₹5,000 through ₹1,50,000.
- When paying a user, the app sends the money to their default account: the account with the lowest account ID. The sender does not select a recipient account.
- Each bank account can send up to ₹50,000 total per database day. Incoming payments are not capped.
- The account screen shows the remaining outgoing amount for the current day after the balance is checked or a payment is made.

To inspect recent transactions in pgAdmin, run:
SELECT * FROM log ORDER BY log_id DESC;
