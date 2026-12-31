defmodule Kanban.Devices.AppAttest.VerifierTest do
  @moduledoc """
  Each of Apple's steps alone: one statement that breaks that step and no other,
  and the reason it is refused for.
  """
  use ExUnit.Case, async: true

  import Kanban.AppAttestFixtures

  alias Kanban.Devices.AppAttest.RootCertificate
  alias Kanban.Devices.AppAttest.Verifier

  @now ~U[2026-12-31 12:00:00Z]
  @challenge "fixture-challenge"

  setup_all do
    %{ca: apple_ca_fixture(now: @now)}
  end

  defp expected(ca, key_id, overrides \\ %{}) do
    Map.merge(
      %{
        key_id: key_id,
        client_data_hash: :crypto.hash(:sha256, @challenge),
        app_id: app_id(),
        environments: [:production],
        root: ca.root,
        now: @now
      },
      overrides
    )
  end

  # Makes a statement that is right but for `opts`, and checks it.
  defp attest(ca, opts \\ [], overrides \\ %{}) do
    made = attestation_fixture(ca, @challenge, opts)
    Verifier.attestation(made.attestation, expected(ca, made.key_id, overrides))
  end

  describe "the root certificate" do
    test "is Apple's App Attestation Root CA, byte for byte" do
      assert :sha256 |> :crypto.hash(RootCertificate.der()) |> Base.encode16() ==
               "1CB9823BA28BA6AD2D33A006941DE2AE4F513EF1D4E831B9F7E0FA7B6242C932"
    end
  end

  describe "attestation/2 with Apple's published example" do
    test "app_attest_test: Apple's published example passes" do
      %{attestation: attestation, expected: expected} = apple_example()

      assert {:ok, %{environment: :production, public_key: public_key}} =
               Verifier.attestation(attestation, expected)

      # The key id Apple publishes beside it is the hash of this key.
      assert :crypto.hash(:sha256, public_key) == expected.key_id
    end

    test "the example is refused as a build of ours, being part of the system" do
      %{attestation: attestation, expected: expected} = apple_example()

      assert Verifier.attestation(attestation, Map.delete(expected, :categories)) ==
               {:error, :distribution}
    end

    test "the example is refused once its certificates ran out" do
      %{attestation: attestation, expected: expected} = apple_example()

      assert Verifier.attestation(attestation, %{expected | now: ~U[2026-04-23 18:13:12Z]}) ==
               Verifier.attestation(attestation, expected)

      assert Verifier.attestation(attestation, %{expected | now: ~U[2026-04-23 18:13:13Z]}) ==
               {:error, :chain}
    end

    test "the example is refused before its certificates were in date" do
      %{attestation: attestation, expected: expected} = apple_example()

      assert Verifier.attestation(attestation, %{expected | now: ~U[2026-04-20 18:13:11Z]}) ==
               {:error, :chain}
    end

    test "the example is refused for another challenge" do
      %{attestation: attestation, expected: expected} = apple_example()

      assert Verifier.attestation(attestation, %{expected | client_data_hash: "another"}) ==
               {:error, :nonce}
    end
  end

  describe "attestation/2, step 1: the certificates" do
    test "a genuine statement passes and returns the key", %{ca: ca} do
      made = attestation_fixture(ca, @challenge)

      assert Verifier.attestation(made.attestation, expected(ca, made.key_id)) ==
               {:ok, %{public_key: made.public_key, environment: :production}}
    end

    test "a chain to another root is refused", %{ca: ca} do
      assert attest(ca, [], %{root: apple_ca_fixture(now: @now).root}) == {:error, :chain}
    end

    test "a chain to our own root is refused against Apple's", %{ca: ca} do
      assert attest(ca, [], %{root: RootCertificate.der()}) == {:error, :chain}
    end

    test "an intermediate of another root with the same name is refused", %{ca: ca} do
      other = apple_ca_fixture(now: @now)

      assert attest(ca,
               certificates: fn [leaf, _ours] ->
                 [leaf, X509.Certificate.to_der(other.intermediate)]
               end
             ) == {:error, :chain}
    end

    test "a leaf without its intermediate, or with one certificate more, is refused", %{ca: ca} do
      assert attest(ca, certificates: fn [leaf, _intermediate] -> [leaf] end) == {:error, :chain}
      assert attest(ca, certificates: fn both -> both ++ [ca.root] end) == {:error, :chain}
      assert attest(ca, certificates: fn _both -> [] end) == {:error, :chain}
    end

    test "the two certificates in the wrong order are refused", %{ca: ca} do
      assert attest(ca, certificates: &Enum.reverse/1) == {:error, :chain}
    end

    test "an intermediate that may not sign certificates is refused" do
      ca = apple_ca_fixture(now: @now, intermediate: [template: :server])
      assert attest(ca) == {:error, :chain}
    end

    test "a device certificate that ran out, or is not in date yet, is refused", %{ca: ca} do
      ended = validity(DateTime.add(@now, -2, :day), DateTime.add(@now, -1, :second))
      later = validity(DateTime.add(@now, 1, :second), DateTime.add(@now, 2, :day))

      assert attest(ca, leaf_validity: ended) == {:error, :chain}
      assert attest(ca, leaf_validity: later) == {:error, :chain}
    end

    test "a device certificate is taken in its first and its last second", %{ca: ca} do
      ends_now = validity(DateTime.add(@now, -2, :day), @now)
      starts_now = validity(@now, DateTime.add(@now, 2, :day))

      assert {:ok, _proof} = attest(ca, leaf_validity: ends_now)
      assert {:ok, _proof} = attest(ca, leaf_validity: starts_now)
    end

    test "an intermediate or a root that ran out is refused" do
      ended = validity(DateTime.add(@now, -2, :day), DateTime.add(@now, -1, :second))

      assert attest(apple_ca_fixture(now: @now, intermediate: [validity: ended])) ==
               {:error, :chain}

      assert attest(apple_ca_fixture(now: @now, root_validity: ended)) == {:error, :chain}
    end

    test "a certificate valid past 2049, whose date is written the long way, is read" do
      long = validity(DateTime.add(@now, -1, :day), ~U[2060-01-01 00:00:00Z])
      ca = apple_ca_fixture(now: @now, intermediate: [validity: long])

      assert {:ok, _proof} = attest(ca)
    end

    test "a key of another curve is refused", %{ca: ca} do
      assert attest(ca, curve: :secp384r1) == {:error, :chain}
    end
  end

  describe "attestation/2, steps 2 to 5: the challenge and the key" do
    test "a statement made for another challenge is refused", %{ca: ca} do
      other = %{client_data_hash: :crypto.hash(:sha256, "another challenge")}
      assert attest(ca, [], other) == {:error, :nonce}
    end

    test "a certificate with another nonce, or none, is refused", %{ca: ca} do
      assert attest(ca, nonce: :crypto.strong_rand_bytes(32)) == {:error, :nonce}
      assert attest(ca, leaf_extensions: []) == {:error, :nonce}
    end

    test "a nonce of another length is refused", %{ca: ca} do
      assert attest(ca, leaf_extensions: [nonce: nonce_extension(<<0::248>>)]) ==
               {:error, :nonce}
    end

    test "a key id that is not the hash of the certificate's key is refused", %{ca: ca} do
      made = attestation_fixture(ca, @challenge)
      other = attestation_fixture(ca, @challenge)

      assert Verifier.attestation(made.attestation, expected(ca, other.key_id)) ==
               {:error, :key_id}
    end
  end

  describe "attestation/2, steps 6 to 9: the app and the environment" do
    test "another app id is refused", %{ca: ca} do
      assert attest(ca, app_id: "TEST123456.com.stride.other") == {:error, :app_id}
      assert attest(ca, app_id: "OTHER23456.com.stride.test") == {:error, :app_id}
    end

    test "a key that already signed something is refused", %{ca: ca} do
      assert attest(ca, counter: 1) == {:error, :counter}
    end

    test "a development attestation is refused in production", %{ca: ca} do
      assert attest(ca, environment: :development) == {:error, :environment}
    end

    test "a development attestation passes where development is taken", %{ca: ca} do
      assert {:ok, %{environment: :development}} =
               attest(ca, [environment: :development], %{
                 environments: [:production, :development]
               })
    end

    test "a production attestation is refused where only development is taken", %{ca: ca} do
      assert attest(ca, [], %{environments: [:development]}) == {:error, :environment}
    end

    test "an environment Apple does not name is refused", %{ca: ca} do
      every = %{environments: [:production, :development]}

      assert attest(ca, [aaguid: "appattestsandbox"], every) == {:error, :environment}
      assert attest(ca, [aaguid: <<0::128>>], every) == {:error, :environment}
      # "appattest" padded with a space where Apple pads with zeros.
      assert attest(ca, [aaguid: "appattest       "], every) == {:error, :environment}
    end

    test "a credential id that is not the key id is refused", %{ca: ca} do
      assert attest(ca, credential_id: :crypto.strong_rand_bytes(32)) ==
               {:error, :credential_id}

      assert attest(ca, credential_id: "") == {:error, :credential_id}
    end
  end

  describe "attestation/2, steps 10 and 11: the build" do
    test "a TestFlight and an App Store build pass", %{ca: ca} do
      assert {:ok, _proof} = attest(ca, extensions: build_extensions(2))
      assert {:ok, _proof} = attest(ca, extensions: build_extensions(4))
    end

    test "a build from anywhere else is refused in production", %{ca: ca} do
      taken =
        Enum.filter(0..11, &match?({:ok, _proof}, attest(ca, extensions: build_extensions(&1))))

      assert taken == [2, 4]
    end

    test "in development only a developer's own build passes", %{ca: ca} do
      development = fn category ->
        attest(
          ca,
          [environment: :development, extensions: build_extensions(category)],
          %{environments: [:development]}
        )
      end

      assert Enum.filter(0..11, &match?({:ok, _proof}, development.(&1))) == [3]
    end

    test "a build with a version but no origin is refused", %{ca: ca} do
      assert attest(ca, extensions: %{"apple_bundle_version_01" => "42"}) ==
               {:error, :distribution}
    end

    test "an origin written another way than Apple writes it is refused", %{ca: ca} do
      wrong = fn value ->
        attest(ca, extensions: %{build_extensions(4) | "apple_validation_category_01" => value})
      end

      one_byte = bytes(<<4>>)
      highest_byte_first = bytes(<<4::32>>)

      assert wrong.(one_byte) == {:error, :distribution}
      assert wrong.(highest_byte_first) == {:error, :distribution}
      assert wrong.("4") == {:error, :distribution}
    end

    test "a version that is missing, empty, too long or not text is refused", %{ca: ca} do
      version = fn value -> attest(ca, extensions: build_extensions(4, value)) end

      missing = 4 |> build_extensions() |> Map.delete("apple_bundle_version_01")
      longest = String.duplicate("1", 64)

      assert attest(ca, extensions: missing) == {:error, :bundle_version}
      assert version.("") == {:error, :bundle_version}
      assert version.(longest <> "1") == {:error, :bundle_version}
      assert version.(42) == {:error, :bundle_version}
      assert {:ok, _proof} = version.(longest)
    end

    test "no build at all passes, as an iPhone before iOS 27 sends it", %{ca: ca} do
      assert {:ok, _proof} = attest(ca, extensions: nil)
    end

    test "an empty map of extensions is refused", %{ca: ca} do
      assert attest(ca, extensions: %{}) == {:error, :distribution}
    end
  end

  describe "attestation/2 with broken or huge input" do
    # What the statement `raw` is refused for, checked against a real key id.
    defp refusal(ca, raw), do: Verifier.attestation(raw, expected(ca, <<0::256>>))

    # The same for `bytes`, sent in base64 as they should be.
    defp bytes_refusal(ca, bytes), do: refusal(ca, Base.encode64(bytes))

    test "text that is not CBOR is refused without a crash", %{ca: ca} do
      assert bytes_refusal(ca, "not cbor at all") == {:error, :malformed}
      assert bytes_refusal(ca, <<0xFF>>) == {:error, :malformed}
      assert bytes_refusal(ca, <<0x1C>>) == {:error, :malformed}
    end

    test "text that is not base64, and no text at all, is refused", %{ca: ca} do
      assert refusal(ca, "") == {:error, :malformed}
      assert refusal(ca, "%%%") == {:error, :malformed}
      assert refusal(ca, "\0\0\0\0") == {:error, :malformed}
      assert refusal(ca, <<0xFF, 0xFE, 0xFD, 0xFC>>) == {:error, :malformed}
    end

    test "CBOR that is not Apple's object is refused", %{ca: ca} do
      assert attest(ca, object: fn _object -> 42 end) == {:error, :malformed}
      assert attest(ca, object: fn _object -> [] end) == {:error, :malformed}
      assert attest(ca, object: fn _object -> %{} end) == {:error, :malformed}
      assert attest(ca, object: &Map.take(&1, ["fmt"])) == {:error, :malformed}
      assert attest(ca, object: &Map.delete(&1, "authData")) == {:error, :malformed}
      assert attest(ca, object: &Map.delete(&1, "attStmt")) == {:error, :malformed}
    end

    test "a statement of another format is refused", %{ca: ca} do
      assert attest(ca, object: &%{&1 | "fmt" => "packed"}) == {:error, :malformed}
      assert attest(ca, object: &Map.delete(&1, "fmt")) == {:error, :malformed}
    end

    test "fields of another type are refused", %{ca: ca} do
      assert attest(ca, object: &%{&1 | "authData" => "text"}) == {:error, :malformed}
      assert attest(ca, object: &%{&1 | "authData" => 1}) == {:error, :malformed}
      assert attest(ca, object: &%{&1 | "attStmt" => []}) == {:error, :malformed}
      assert attest(ca, object: &%{&1 | "attStmt" => %{"x5c" => "text"}}) == {:error, :malformed}

      assert attest(ca, object: &%{&1 | "attStmt" => %{"x5c" => [1, 2]}}) ==
               {:error, :malformed}
    end

    test "certificates that are not certificates are refused", %{ca: ca} do
      assert attest(ca, certificates: fn _both -> ["", ""] end) == {:error, :malformed}

      assert attest(ca, certificates: fn _both -> [<<0x30, 0x80>>, <<0::800>>] end) ==
               {:error, :malformed}
    end

    test "device data that is cut short is refused", %{ca: ca} do
      made = attestation_fixture(ca, @challenge)

      {:ok, %{"authData" => %{value: auth_data}} = object, ""} =
        made.attestation |> Base.decode64!() |> CBOR.decode()

      results =
        for length <- [0, 1, 32, 37, 53, 55, 60, 87, byte_size(auth_data) - 1] do
          short = auth_data |> binary_part(0, length) |> bytes()

          %{object | "authData" => short}
          |> encode_cbor()
          |> Verifier.attestation(expected(ca, made.key_id))
        end

      assert Enum.uniq(results) == [{:error, :malformed}]
    end

    test "anything after the object, or after the device data, is refused", %{ca: ca} do
      made = attestation_fixture(ca, @challenge)
      longer = Base.encode64(Base.decode64!(made.attestation) <> <<0>>)

      assert Verifier.attestation(longer, expected(ca, made.key_id)) == {:error, :malformed}

      extensions = 4 |> build_extensions() |> CBOR.encode()
      assert attest(ca, extensions: extensions <> <<0>>) == {:error, :malformed}

      # A list, and bytes, where the map of extensions belongs.
      assert attest(ca, extensions: <<0x80>>) == {:error, :malformed}
      assert attest(ca, extensions: <<0x41, 0x00>>) == {:error, :malformed}
    end

    test "a length of 2^64 bytes, items or keys is refused at once", %{ca: ca} do
      most = <<0xFFFFFFFFFFFFFFFF::64>>

      assert bytes_refusal(ca, <<0x5B>> <> most) == {:error, :malformed}
      assert bytes_refusal(ca, <<0x7B>> <> most) == {:error, :malformed}
      assert bytes_refusal(ca, <<0x9B>> <> most) == {:error, :malformed}
      assert bytes_refusal(ca, <<0xBB>> <> most) == {:error, :malformed}
    end

    test "lists and tags nested as deep as the limit allows are refused", %{ca: ca} do
      lists = String.duplicate(<<0x81>>, 16_383)
      tags = String.duplicate(<<0xC1>>, 16_383)

      # Cut off at the bottom, and whole.
      assert bytes_refusal(ca, lists) == {:error, :malformed}
      assert bytes_refusal(ca, tags) == {:error, :malformed}
      assert bytes_refusal(ca, lists <> <<0x01>>) == {:error, :malformed}
    end

    test "a statement over the limit is refused before it is decoded", %{ca: ca} do
      # Not base64 either, so a refusal for its size shows it was not decoded.
      largest = String.duplicate("%", 21_848)
      huge = String.duplicate("%", 1_000_000)

      assert refusal(ca, largest) == {:error, :malformed}
      assert refusal(ca, largest <> "%") == {:error, :too_large}
      assert refusal(ca, huge) == {:error, :too_large}
    end

    test "a statement with any one byte changed is refused or proves the same key", %{ca: ca} do
      made = attestation_fixture(ca, @challenge)
      raw = Base.decode64!(made.attestation)
      expected = expected(ca, made.key_id)
      right = Verifier.attestation(made.attestation, expected)

      # Bytes nothing signs, such as the receipt's, may change; the answer may not.
      results =
        for at <- 0..(byte_size(raw) - 1)//7 do
          <<before::binary-size(^at), byte, rest::binary>> = raw
          changed = <<before::binary, Bitwise.bxor(byte, 0x01), rest::binary>>
          changed |> Base.encode64() |> Verifier.attestation(expected)
        end

      assert Enum.reject(results, &(&1 == right or match?({:error, _reason}, &1))) == []
      assert {:error, :chain} in results
      assert {:error, :malformed} in results
    end
  end

  describe "assertion/3" do
    setup %{ca: ca} do
      ca |> attestation_fixture(@challenge) |> Map.put(:data, client_data("a new challenge"))
    end

    defp assert_with(made, encoded, overrides \\ %{}) do
      Verifier.assertion(
        encoded,
        made.data,
        Map.merge(
          %{public_key: made.public_key, app_id: app_id(), environment: :production},
          overrides
        )
      )
    end

    test "a genuine signature passes and returns its counter", made do
      assert assert_with(made, assertion_fixture(made.private_key, made.data, counter: 7)) ==
               {:ok, 7}
    end

    test "the highest counter there is, is read", made do
      highest = 0xFFFFFFFF

      assert assert_with(made, assertion_fixture(made.private_key, made.data, counter: highest)) ==
               {:ok, highest}
    end

    test "a signature over other data is refused", made do
      assert assert_with(made, assertion_fixture(made.private_key, made.data <> " ")) ==
               {:error, :signature}
    end

    test "a signature by another key is refused", made do
      other = X509.PrivateKey.new_ec(:secp256r1)

      assert assert_with(made, assertion_fixture(other, made.data)) == {:error, :signature}
    end

    test "a counter changed after signing is refused", made do
      {:ok, object, ""} =
        made.private_key
        |> assertion_fixture(made.data, counter: 1)
        |> Base.decode64!()
        |> CBOR.decode()

      <<app::binary-32, flags, 1::32>> = object["authenticatorData"].value
      raised = %{object | "authenticatorData" => bytes(<<app::binary-32, flags, 2::32>>)}

      assert assert_with(made, raised |> CBOR.encode() |> Base.encode64()) ==
               {:error, :signature}
    end

    test "a signature that is not one is refused", made do
      signed_as = &assertion_fixture(made.private_key, made.data, signature: &1)

      assert assert_with(made, signed_as.("")) == {:error, :signature}
      assert assert_with(made, signed_as.("not a signature")) == {:error, :signature}

      assert assert_with(made, signed_as.(<<0x30, 0x06, 2, 1, 0, 2, 1, 0>>)) ==
               {:error, :signature}
    end

    test "a signature for another app is refused", made do
      other = assertion_fixture(made.private_key, made.data, app_id: "TEST123456.com.other")

      assert assert_with(made, other) == {:error, :app_id}
    end

    test "the build is checked under either name Apple gives its values", made do
      check = fn extensions ->
        assert_with(made, assertion_fixture(made.private_key, made.data, extensions: extensions))
      end

      other_names = fn category, version ->
        %{"validationCategory" => bytes(<<category::little-32>>), "bundleVersion" => version}
      end

      assert 4 |> build_extensions() |> check.() == {:ok, 1}
      assert 4 |> other_names.("42") |> check.() == {:ok, 1}
      assert 3 |> build_extensions() |> check.() == {:error, :distribution}
      assert 3 |> other_names.("42") |> check.() == {:error, :distribution}
      assert 4 |> other_names.("") |> check.() == {:error, :bundle_version}
    end

    test "a developer's build passes only for a key of the development environment", made do
      signed = assertion_fixture(made.private_key, made.data, extensions: build_extensions(3))

      assert assert_with(made, signed, %{environment: :development}) == {:ok, 1}
      assert assert_with(made, signed) == {:error, :distribution}
    end

    test "broken or huge input is refused without a crash", made do
      shape = &assertion_fixture(made.private_key, made.data, object: &1)

      assert assert_with(made, "%%%") == {:error, :malformed}
      assert assert_with(made, Base.encode64("not cbor")) == {:error, :malformed}
      assert assert_with(made, shape.(fn _object -> [] end)) == {:error, :malformed}
      assert assert_with(made, shape.(&Map.delete(&1, "signature"))) == {:error, :malformed}

      assert assert_with(made, shape.(&%{&1 | "authenticatorData" => bytes(<<0::288>>)})) ==
               {:error, :malformed}

      assert assert_with(made, shape.(&%{&1 | "signature" => 1})) == {:error, :malformed}
      assert assert_with(made, String.duplicate("A", 21_852)) == {:error, :too_large}
    end
  end
end
