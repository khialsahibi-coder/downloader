"""
Run ONCE on the machine that hosts the server to link your Telegram account:

    pip install telethon
    python tg_login.py

1. Get an API ID and API hash at https://my.telegram.org  ->  API development tools.
2. Enter them here, then your phone number and the code Telegram sends you.
3. Copy the three values it prints into the environment of the server:
       TG_API_ID=...   TG_API_HASH=...   TG_SESSION=...

TG_SESSION gives full access to your Telegram account. Keep it private and never
expose the server to the internet without KHS_TOKEN.
"""
import asyncio

from telethon import TelegramClient
from telethon.sessions import StringSession

api_id = int(input("API ID: ").strip())
api_hash = input("API hash: ").strip()


async def main():
    async with TelegramClient(StringSession(), api_id, api_hash) as client:  # asks phone + code
        print("\nAdd these to your server environment:\n")
        print(f"TG_API_ID={api_id}")
        print(f"TG_API_HASH={api_hash}")
        print(f"TG_SESSION={client.session.save()}")


asyncio.run(main())
