defmodule Kanban.Repo.Migrations.CreateLegalHolds do
  use Ecto.Migration

  # legal_holds and legal_hold_release_requests are a permanent record: a hold
  # is never deleted, only released, and a release request is kept whether it
  # is cancelled or applied (RETENTION-AND-LEGAL-HOLD-DESIGN.md sections 6.1,
  # 7.2 and 9.2). The trigger functions below are the enforcement point, so
  # the rules hold for every database client, not just the LegalHolds context.
  #
  # legal_holds:
  #   * DELETE and TRUNCATE are always refused.
  #   * An INSERT with released_at already set is refused.
  #   * An UPDATE is allowed only when it does exactly one of:
  #       (a) sets released_at once, from empty, while the hold has an open
  #           release request whose effective_at has passed (the database half
  #           of the 7-day wait, D10), to a time no earlier than that
  #           effective_at and no later than now (five minutes' clock skew);
  #       (b) clears placed_by_id, as the on_delete: :nilify_all foreign key
  #           does when that account is deleted. As for audit_events, the
  #           cascade runs from inside Postgres's own RI trigger (so
  #           pg_trigger_depth() > 1) and the whole row apart from that column
  #           must be unchanged; the account must also be gone, so an update
  #           from any other trigger can't clear a live placer;
  #       (c) rewrites reason, so the encryption key can be rotated. The
  #           rotation must say so in its own transaction with
  #           SET LOCAL kanban.legal_hold_reason_rotation = 'on'; any other
  #           change to reason is refused.
  #     Every other column is fixed once the hold is placed.
  #
  # legal_hold_release_requests:
  #   * DELETE and TRUNCATE are always refused.
  #   * An INSERT must be open (not cancelled, not applied), its requested_at
  #     must be the database's own clock (within five minutes, for clock skew)
  #     so a backdated request can't skip the 7-day wait, and it is refused for
  #     a hold that is released or already has an open request.
  #   * An UPDATE is allowed only when it does exactly one of: sets
  #     cancelled_at (now, within five minutes) and cancelled_by_id once on an
  #     open request whose hold is not released; sets applied_at once, between
  #     effective_at and now, on an open request whose effective_at has passed
  #     and whose hold is already released; or clears requested_by_id or
  #     cancelled_by_id through the foreign key once that account is gone.
  #     The note, legal_hold_id, requester, requested_at and effective_at
  #     never change.
  #
  # The nightly release (H7) must set the hold's released_at BEFORE it sets
  # the request's applied_at, in one transaction: released_at is only allowed
  # while an open request is due, and applying the request closes it.
  #
  # Time checks use statement_timestamp() AT TIME ZONE 'UTC' because the
  # columns are timestamp without time zone holding UTC, and now() is fixed at
  # the start of the transaction.
  #
  # The guards raise a plain exception (SQLSTATE P0001) whose message names the
  # rule only, never a matter name, reason or note. KLH01 is reserved for the
  # held-row refusal that Kanban.LegalHolds.Enforcement will map (H4); no
  # guard here raises it.
  #
  # Every guard trigger is ENABLE ALWAYS, so it still fires when a session sets
  # session_replication_role = replica.
  #
  # Both functions pin their search path, so every table they read is
  # schema-qualified.
  def up do
    create table(:legal_holds) do
      add :organization_id, references(:organizations, on_delete: :restrict), null: false
      add :matter_name, :string, size: 120, null: false
      # Ciphertext (Kanban.Encryption.EncryptedBinary): its 2,000-character
      # limit is checked in the changeset before encryption, never here.
      add :reason, :binary, null: false
      add :scope_type, :string, null: false
      add :scope_id, :bigint, null: false
      add :pauses_audit_retention, :boolean, null: false, default: false
      add :placed_by_id, references(:users, on_delete: :nilify_all)
      add :placed_at, :utc_datetime, null: false
      add :released_at, :utc_datetime
    end

    create constraint(:legal_holds, :legal_holds_scope_type_check,
             check: "scope_type IN ('organization', 'workspace', 'board')"
           )

    create constraint(:legal_holds, :legal_holds_audit_pause_scope_check,
             check: "NOT pauses_audit_retention OR scope_type = 'organization'"
           )

    create index(:legal_holds, [:scope_type, :scope_id],
             where: "released_at IS NULL",
             name: :legal_holds_active_scope_index
           )

    create index(:legal_holds, [:organization_id])

    create table(:legal_hold_release_requests) do
      add :legal_hold_id, references(:legal_holds, on_delete: :restrict), null: false
      add :requested_by_id, references(:users, on_delete: :nilify_all)
      add :requested_at, :utc_datetime, null: false
      add :note, :string, size: 500, null: false
      add :effective_at, :utc_datetime, null: false
      add :cancelled_at, :utc_datetime
      add :cancelled_by_id, references(:users, on_delete: :nilify_all)
      add :applied_at, :utc_datetime
    end

    create constraint(
             :legal_hold_release_requests,
             :legal_hold_release_requests_effective_at_check,
             check: "effective_at = requested_at + interval '7 days'"
           )

    create unique_index(:legal_hold_release_requests, [:legal_hold_id],
             where: "cancelled_at IS NULL AND applied_at IS NULL",
             name: :legal_hold_release_requests_one_open_index
           )

    create index(:legal_hold_release_requests, [:effective_at],
             where: "cancelled_at IS NULL AND applied_at IS NULL",
             name: :legal_hold_release_requests_open_effective_at_index
           )

    execute """
    CREATE FUNCTION public.legal_holds_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path = pg_catalog, pg_temp
    AS $guard$
    BEGIN
      IF TG_OP = 'TRUNCATE' THEN
        RAISE EXCEPTION 'legal_holds rows are permanent: TRUNCATE is not permitted';
      END IF;

      IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'legal_holds rows are permanent: a hold can''t be deleted, only released';
      END IF;

      IF TG_OP = 'INSERT' THEN
        IF NEW.released_at IS NOT NULL THEN
          RAISE EXCEPTION 'legal_holds: a hold can''t be inserted already released';
        END IF;

        RETURN NEW;
      END IF;

      -- (a) released_at set once, while an open request is due
      IF OLD.released_at IS NULL
         AND NEW.released_at IS NOT NULL
         AND (to_jsonb(NEW) - 'released_at') = (to_jsonb(OLD) - 'released_at') THEN
        PERFORM 1
        FROM public.legal_hold_release_requests r
        WHERE r.legal_hold_id = OLD.id
          AND r.cancelled_at IS NULL
          AND r.applied_at IS NULL
          AND r.effective_at <= (statement_timestamp() AT TIME ZONE 'UTC')
          AND NEW.released_at >= r.effective_at
          AND NEW.released_at <= (statement_timestamp() AT TIME ZONE 'UTC') + interval '5 minutes'
        FOR SHARE;

        IF FOUND THEN
          RETURN NEW;
        END IF;

        RAISE EXCEPTION 'legal_holds: released_at can only be set while an open release request is past its effective_at, to a time between that effective_at and now';
      END IF;

      -- (b) placed_by_id cleared by the foreign key when the account is deleted
      IF pg_trigger_depth() > 1
         AND OLD.placed_by_id IS NOT NULL
         AND NEW.placed_by_id IS NULL
         AND NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = OLD.placed_by_id)
         AND (to_jsonb(NEW) - 'placed_by_id') = (to_jsonb(OLD) - 'placed_by_id') THEN
        RETURN NEW;
      END IF;

      -- (c) reason rewritten by a key rotation that says so in its transaction
      IF NEW.reason IS DISTINCT FROM OLD.reason
         AND (to_jsonb(NEW) - 'reason') = (to_jsonb(OLD) - 'reason')
         AND current_setting('kanban.legal_hold_reason_rotation', true) = 'on' THEN
        RETURN NEW;
      END IF;

      RAISE EXCEPTION 'legal_holds: a hold''s columns are fixed once placed; only released_at, the reason''s encryption and a deleted account''s placed_by_id can change';
    END;
    $guard$
    """

    execute """
    CREATE TRIGGER legal_holds_guard_rows
    BEFORE INSERT OR UPDATE OR DELETE ON legal_holds
    FOR EACH ROW EXECUTE FUNCTION public.legal_holds_guard()
    """

    execute """
    CREATE TRIGGER legal_holds_guard_truncate
    BEFORE TRUNCATE ON legal_holds
    FOR EACH STATEMENT EXECUTE FUNCTION public.legal_holds_guard()
    """

    execute "ALTER TABLE legal_holds ENABLE ALWAYS TRIGGER legal_holds_guard_rows"
    execute "ALTER TABLE legal_holds ENABLE ALWAYS TRIGGER legal_holds_guard_truncate"

    execute """
    CREATE FUNCTION public.legal_hold_release_requests_guard() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path = pg_catalog, pg_temp
    AS $guard$
    DECLARE
      hold_released_at timestamp;
      was_open boolean;
      now_utc timestamp;
    BEGIN
      IF TG_OP = 'TRUNCATE' THEN
        RAISE EXCEPTION 'legal_hold_release_requests rows are permanent: TRUNCATE is not permitted';
      END IF;

      IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'legal_hold_release_requests rows are permanent: a release request can''t be deleted';
      END IF;

      IF TG_OP = 'INSERT' THEN
        IF NEW.cancelled_at IS NOT NULL
           OR NEW.cancelled_by_id IS NOT NULL
           OR NEW.applied_at IS NOT NULL THEN
          RAISE EXCEPTION 'legal_hold_release_requests: a release request must be inserted open';
        END IF;

        IF NEW.requested_at < (statement_timestamp() AT TIME ZONE 'UTC') - interval '5 minutes'
           OR NEW.requested_at > (statement_timestamp() AT TIME ZONE 'UTC') + interval '5 minutes' THEN
          RAISE EXCEPTION 'legal_hold_release_requests: requested_at must be the time the request is made';
        END IF;

        SELECT h.released_at INTO hold_released_at
        FROM public.legal_holds h
        WHERE h.id = NEW.legal_hold_id;

        IF hold_released_at IS NOT NULL THEN
          RAISE EXCEPTION 'legal_hold_release_requests: a released hold can''t be asked for release';
        END IF;

        IF EXISTS (
          SELECT 1
          FROM public.legal_hold_release_requests r
          WHERE r.legal_hold_id = NEW.legal_hold_id
            AND r.cancelled_at IS NULL
            AND r.applied_at IS NULL
        ) THEN
          RAISE EXCEPTION 'legal_hold_release_requests: a hold can have only one open release request';
        END IF;

        RETURN NEW;
      END IF;

      was_open := OLD.cancelled_at IS NULL AND OLD.applied_at IS NULL;
      now_utc := statement_timestamp() AT TIME ZONE 'UTC';

      SELECT h.released_at INTO hold_released_at
      FROM public.legal_holds h
      WHERE h.id = OLD.legal_hold_id;

      -- cancelled once, now, on an open request whose hold is not released
      IF was_open
         AND NEW.cancelled_at IS NOT NULL
         AND NEW.cancelled_by_id IS NOT NULL
         AND (to_jsonb(NEW) - ARRAY['cancelled_at', 'cancelled_by_id'])
             = (to_jsonb(OLD) - ARRAY['cancelled_at', 'cancelled_by_id']) THEN
        IF hold_released_at IS NOT NULL THEN
          RAISE EXCEPTION 'legal_hold_release_requests: a released hold''s request can''t be cancelled';
        END IF;

        IF NEW.cancelled_at >= OLD.requested_at
           AND NEW.cancelled_at BETWEEN now_utc - interval '5 minutes' AND now_utc + interval '5 minutes' THEN
          RETURN NEW;
        END IF;
      END IF;

      -- applied once, on an open request that is due, after its hold is
      -- released, at a time between effective_at and now
      IF was_open
         AND NEW.applied_at IS NOT NULL
         AND (to_jsonb(NEW) - 'applied_at') = (to_jsonb(OLD) - 'applied_at') THEN
        IF hold_released_at IS NULL THEN
          RAISE EXCEPTION 'legal_hold_release_requests: a request can only be applied once its hold is released';
        END IF;

        IF OLD.effective_at <= now_utc
           AND NEW.applied_at >= OLD.effective_at
           AND NEW.applied_at <= now_utc + interval '5 minutes' THEN
          RETURN NEW;
        END IF;
      END IF;

      -- requested_by_id or cancelled_by_id cleared by the foreign key, only
      -- once that account is gone
      IF pg_trigger_depth() > 1
         AND OLD.requested_by_id IS NOT NULL
         AND NEW.requested_by_id IS NULL
         AND NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = OLD.requested_by_id)
         AND (to_jsonb(NEW) - 'requested_by_id') = (to_jsonb(OLD) - 'requested_by_id') THEN
        RETURN NEW;
      END IF;

      IF pg_trigger_depth() > 1
         AND OLD.cancelled_by_id IS NOT NULL
         AND NEW.cancelled_by_id IS NULL
         AND NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = OLD.cancelled_by_id)
         AND (to_jsonb(NEW) - 'cancelled_by_id') = (to_jsonb(OLD) - 'cancelled_by_id') THEN
        RETURN NEW;
      END IF;

      RAISE EXCEPTION 'legal_hold_release_requests: a release request''s note, requester and dates are fixed; it can only be cancelled or applied once while open';
    END;
    $guard$
    """

    execute """
    CREATE TRIGGER legal_hold_release_requests_guard_rows
    BEFORE INSERT OR UPDATE OR DELETE ON legal_hold_release_requests
    FOR EACH ROW EXECUTE FUNCTION public.legal_hold_release_requests_guard()
    """

    execute """
    CREATE TRIGGER legal_hold_release_requests_guard_truncate
    BEFORE TRUNCATE ON legal_hold_release_requests
    FOR EACH STATEMENT EXECUTE FUNCTION public.legal_hold_release_requests_guard()
    """

    execute "ALTER TABLE legal_hold_release_requests ENABLE ALWAYS TRIGGER legal_hold_release_requests_guard_rows"

    execute "ALTER TABLE legal_hold_release_requests ENABLE ALWAYS TRIGGER legal_hold_release_requests_guard_truncate"
  end

  def down do
    drop table(:legal_hold_release_requests)
    drop table(:legal_holds)
    execute "DROP FUNCTION IF EXISTS public.legal_hold_release_requests_guard()"
    execute "DROP FUNCTION IF EXISTS public.legal_holds_guard()"
  end
end
