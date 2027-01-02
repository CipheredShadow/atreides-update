# From files to the server

Up to 0.22.0 friends sent each other files. From 0.23.0 on the app uses a server.

1. Updating changes nothing about the old files. They stay in the app's private folder `files/circle`.
2. Once the user has joined, the app says how much they shared before and asks whether to bring it along. Nothing is
   uploaded before they agree.
   The answer counts for that Circle only: someone who joins another one is asked again.
3. Only what **they** wrote is brought along. Each friend brings their own, so nothing is uploaded in someone's name.
4. Comments keep their ids, so answers stay with what they answer. An answer to a friend who hasn't brought theirs along
   yet waits and follows by itself.

Kept: recommendations, ratings, reading statuses, comments, answers, places, opening chapters and dates, and what was
settled. Not kept: who a recommendation was meant for, as members get new ids on the server.

Doing it again adds nothing twice, and nothing that was deleted since comes back. The old files are only ever read, so
they remain as a backup until the app is uninstalled.

The database goes from version 26 to 27 with three new tables. No existing table changes.
