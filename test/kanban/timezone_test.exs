defmodule Kanban.TimezoneTest do
  use ExUnit.Case, async: true

  alias Kanban.Timezone

  describe "local_now/1" do
    test "returns a DateTime carrying the requested zone" do
      now = Timezone.local_now("America/Edmonton")

      assert %DateTime{} = now
      assert now.time_zone == "America/Edmonton"
    end

    test "returns the viewer's local date for a zone east of UTC" do
      expected = "Asia/Tokyo" |> DateTime.now!() |> DateTime.to_date()

      assert Timezone.local_now("Asia/Tokyo") |> DateTime.to_date() == expected
    end

    test "preserves the time of day, unlike local_today/1" do
      # The whole reason this function exists (D212): the estimate needs to know
      # how much of the local day is left, which a Date cannot express.
      #
      # Asserted as a bounded difference from a fresh read rather than by
      # comparing hour fields, which would flake whenever the two reads straddle
      # the top of an hour.
      now = Timezone.local_now("Etc/UTC")

      assert abs(DateTime.diff(DateTime.utc_now(), now, :second)) < 5
    end

    test "falls back to a UTC DateTime for an unknown zone" do
      now = Timezone.local_now("Not/ARealZone")

      assert now.time_zone == "Etc/UTC"
      assert DateTime.to_date(now) == Date.utc_today()
    end

    test "falls back to a UTC DateTime for an empty zone string" do
      now = Timezone.local_now("")

      assert now.time_zone == "Etc/UTC"
      assert DateTime.to_date(now) == Date.utc_today()
    end
  end

  describe "local_today/1" do
    test "returns the viewer's local date for a valid zone" do
      expected = "America/Edmonton" |> DateTime.now!() |> DateTime.to_date()
      assert Timezone.local_today("America/Edmonton") == expected
    end

    test "returns the viewer's local date for a zone east of UTC" do
      expected = "Asia/Tokyo" |> DateTime.now!() |> DateTime.to_date()
      assert Timezone.local_today("Asia/Tokyo") == expected
    end

    test "returns the UTC date for the UTC zone" do
      assert Timezone.local_today("Etc/UTC") == Date.utc_today()
    end

    test "falls back to the UTC date for an unknown zone" do
      assert Timezone.local_today("Not/ARealZone") == Date.utc_today()
    end

    test "falls back to the UTC date for an empty zone string" do
      assert Timezone.local_today("") == Date.utc_today()
    end
  end

  describe "local_time/2" do
    @moment ~U[2026-07-21 12:01:00Z]

    test "is the same instant on the zone's wall clock" do
      local = Timezone.local_time(@moment, "Pacific/Auckland")

      assert DateTime.compare(local, @moment) == :eq
      assert local.time_zone == "Pacific/Auckland"
      assert DateTime.to_naive(local) == ~N[2026-07-22 00:01:00]
    end

    test "uses the offset in force at that moment, on both sides of a clock change" do
      # Auckland goes from UTC+12 to UTC+13 at 14:00 UTC on 2026-09-26.
      before = Timezone.local_time(~U[2026-09-26 13:59:00Z], "Pacific/Auckland")
      later = Timezone.local_time(~U[2026-09-26 14:00:00Z], "Pacific/Auckland")

      assert DateTime.to_naive(before) == ~N[2026-09-27 01:59:00]
      assert DateTime.to_naive(later) == ~N[2026-09-27 03:00:00]
    end

    test "returns the moment unchanged for an unknown zone" do
      assert Timezone.local_time(@moment, "Mars/Olympus") == @moment
    end

    test "returns the moment unchanged for an empty zone" do
      assert Timezone.local_time(@moment, "") == @moment
    end
  end

  describe "local_date/2" do
    test "shifts a UTC timestamp west of UTC into the previous local day" do
      # 05:30 UTC is 23:30 the previous day in Edmonton (MDT, UTC-6) in June.
      assert Timezone.local_date(~U[2026-06-21 05:30:00Z], "America/Edmonton") ==
               ~D[2026-06-20]
    end

    test "shifts a UTC timestamp east of UTC into the next local day" do
      # 20:00 UTC is 05:00 the next day in Tokyo (JST, UTC+9).
      assert Timezone.local_date(~U[2026-06-21 20:00:00Z], "Asia/Tokyo") ==
               ~D[2026-06-22]
    end

    test "keeps the same calendar date for the UTC zone" do
      assert Timezone.local_date(~U[2026-06-21 05:30:00Z], "Etc/UTC") == ~D[2026-06-21]
    end

    test "falls back to the UTC date when the zone is unknown" do
      assert Timezone.local_date(~U[2026-06-21 05:30:00Z], "Not/ARealZone") ==
               ~D[2026-06-21]
    end

    test "falls back to the UTC date for an empty zone string" do
      assert Timezone.local_date(~U[2026-06-21 05:30:00Z], "") == ~D[2026-06-21]
    end
  end

  describe "start_of_local_day/2" do
    test "returns the UTC instant of local midnight for a zone west of UTC" do
      # Midnight Jun 21 in Edmonton (MDT, UTC-6) is 06:00 UTC.
      assert Timezone.start_of_local_day(~D[2026-06-21], "America/Edmonton") ==
               ~U[2026-06-21 06:00:00Z]
    end

    test "returns the UTC instant of local midnight for a zone east of UTC" do
      # Midnight Jun 21 in Tokyo (JST, UTC+9) is 15:00 UTC on Jun 20.
      assert Timezone.start_of_local_day(~D[2026-06-21], "Asia/Tokyo") ==
               ~U[2026-06-20 15:00:00Z]
    end

    test "returns midnight UTC for the UTC zone" do
      assert Timezone.start_of_local_day(~D[2026-06-21], "Etc/UTC") ==
               ~U[2026-06-21 00:00:00Z]
    end

    test "falls back to midnight UTC for an unknown zone" do
      assert Timezone.start_of_local_day(~D[2026-06-21], "Not/ARealZone") ==
               ~U[2026-06-21 00:00:00Z]
    end

    test "falls back to midnight UTC for an empty zone string" do
      assert Timezone.start_of_local_day(~D[2026-06-21], "") ==
               ~U[2026-06-21 00:00:00Z]
    end

    test "resolves a spring-forward gap at midnight to the first valid instant" do
      # Havana sprang forward at midnight on 2015-03-08 (00:00 -> 01:00 CDT),
      # so local midnight never existed; the :gap branch keeps the instant just
      # before the skipped midnight (23:59:59.999999 CST = 04:59:59.999999Z).
      assert Timezone.start_of_local_day(~D[2015-03-08], "America/Havana") ==
               ~U[2015-03-08 04:59:59.999999Z]
    end

    test "resolves an ambiguous fall-back midnight to the first (earlier) instant" do
      # Havana fell back at midnight on 2015-11-01, so 00:00 occurred twice; the
      # :ambiguous branch picks the first occurrence (00:00 CDT = 04:00Z).
      assert Timezone.start_of_local_day(~D[2015-11-01], "America/Havana") ==
               ~U[2015-11-01 04:00:00Z]
    end
  end

  describe "next_local_midnight/2" do
    test "is the start of the zone's next day, whatever the UTC day is" do
      now = ~U[2026-06-21 23:30:00Z]

      assert Timezone.next_local_midnight("Etc/UTC", now) == ~U[2026-06-22 00:00:00Z]
      assert Timezone.next_local_midnight("America/Edmonton", now) == ~U[2026-06-22 06:00:00Z]
      # Already the 22nd in Tokyo.
      assert Timezone.next_local_midnight("Asia/Tokyo", now) == ~U[2026-06-22 15:00:00Z]
    end

    test "at midnight it is the next one" do
      assert Timezone.next_local_midnight("Etc/UTC", ~U[2026-06-22 00:00:00Z]) ==
               ~U[2026-06-23 00:00:00Z]
    end

    test "falls back to UTC for an unknown zone" do
      assert Timezone.next_local_midnight("Not/ARealZone", ~U[2026-06-21 23:30:00Z]) ==
               ~U[2026-06-22 00:00:00Z]
    end
  end

  describe "end_of_local_day/2" do
    test "returns the UTC instant of local end-of-day for a zone west of UTC" do
      # 23:59:59 Jun 21 in Edmonton (MDT, UTC-6) is 05:59:59 UTC on Jun 22.
      assert Timezone.end_of_local_day(~D[2026-06-21], "America/Edmonton") ==
               ~U[2026-06-22 05:59:59Z]
    end

    test "returns the UTC instant of local end-of-day for a zone east of UTC" do
      # 23:59:59 Jun 21 in Tokyo (JST, UTC+9) is 14:59:59 UTC on Jun 21.
      assert Timezone.end_of_local_day(~D[2026-06-21], "Asia/Tokyo") ==
               ~U[2026-06-21 14:59:59Z]
    end

    test "returns 23:59:59 UTC for the UTC zone" do
      assert Timezone.end_of_local_day(~D[2026-06-21], "Etc/UTC") ==
               ~U[2026-06-21 23:59:59Z]
    end

    test "falls back to 23:59:59 UTC for an unknown zone" do
      assert Timezone.end_of_local_day(~D[2026-06-21], "Not/ARealZone") ==
               ~U[2026-06-21 23:59:59Z]
    end

    test "falls back to 23:59:59 UTC for an empty zone string" do
      assert Timezone.end_of_local_day(~D[2026-06-21], "") ==
               ~U[2026-06-21 23:59:59Z]
    end

    test "resolves an ambiguous fall-back end-of-day to the later instant" do
      # São Paulo ended DST at midnight on 2018-02-18, so 23:59:59 on 2018-02-17
      # occurred twice; the :ambiguous branch picks the later occurrence
      # (23:59:59 -03 = 02:59:59Z the next day), keeping the whole local day in.
      assert Timezone.end_of_local_day(~D[2018-02-17], "America/Sao_Paulo") ==
               ~U[2018-02-18 02:59:59Z]
    end
  end
end
