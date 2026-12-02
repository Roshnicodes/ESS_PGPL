require "test_helper"

# PD HR re-opens past months (e.g. Oct and Nov) so late Local Mileage claims can still be filled and sent.
class LocalReopenMonthsTest < ActionDispatch::IntegrationTest
  setup do
    @emp = user("1025")
    @local = { travel_date: nil, place_from: "HO", place_to: "Bank", travel_mode_id: mode("Four Wheeler").id, meter_from: 100, meter_to: 110 }
  end

  def send_local(month)
    m = Date.strptime(month, "%Y-%m")
    post local_mileage_path(month: month), params: { commit_action: "submit", tour_claim: { bank_account_id: @emp.bank_accounts.first.id,
      claim_local_travels_attributes: { "0" => @local.merge(travel_date: m + 4) } } }
  end

  test "closed month stays closed until PD HR re-opens it; then it can be filled and sent till the date" do
    travel_to Date.new(2026, 12, 2) do
      period = LocalMileagePeriod.new(@emp)
      assert_equal Date.new(2026, 11, 1), period.month                 # normal month (cutoff 5)
      assert period.closed?(Date.new(2026, 10, 1))                      # October is closed

      sign_in user("HR001")
      patch reopen_masters_claim_cutoff_rules_path, params: { months: %w[2026-10 2026-11], open_until: "2026-12-15" }
      assert_redirected_to masters_claim_cutoff_rules_path
      get masters_claim_cutoff_rules_path
      assert_match "Open now: Oct-2026, Nov-2026", response.body
      sign_out user("HR001")

      period = LocalMileagePeriod.new(@emp)
      assert_not period.closed?(Date.new(2026, 10, 1))
      assert_equal [ Date.new(2026, 11, 1), Date.new(2026, 10, 1) ], period.open_months

      sign_in @emp
      get new_local_mileage_path
      assert_match "Claim for month:", response.body
      assert_match new_local_mileage_path(month: "2026-10"), response.body

      send_local("2026-10")
      oct = @emp.tours.type_local.find_by(claim_month: Date.new(2026, 10, 1))
      assert oct, "October local claim created"
      assert oct.tour_claim.submitted?
      assert_equal Date.new(2026, 12, 15), oct.tour_claim.local_send_by

      send_local("2026-11")
      assert @emp.tours.type_local.exists?(claim_month: Date.new(2026, 11, 1))

      send_local("2026-10")                                               # second October claim is refused
      assert_equal 1, @emp.tours.type_local.where(claim_month: Date.new(2026, 10, 1)).count
    end
  end

  test "after the open-till date the month closes again; a month not opened cannot be picked" do
    AppSetting.set!(LocalMileagePeriod::OPEN_MONTHS_KEY, "2026-10", by: user("HR001"))
    AppSetting.set!(LocalMileagePeriod::OPEN_UNTIL_KEY, "2026-12-15", by: user("HR001"))
    travel_to Date.new(2026, 12, 2) do
      assert_equal Date.new(2026, 11, 1), LocalMileagePeriod.new(@emp, month: "2026-09").month   # Sept not opened
      assert_equal Date.new(2026, 10, 1), LocalMileagePeriod.new(@emp, month: "2026-10").month
    end
    travel_to Date.new(2026, 12, 16) do
      assert LocalMileagePeriod.new(@emp).closed?(Date.new(2026, 10, 1))
      assert_equal Date.new(2026, 12, 1), LocalMileagePeriod.new(@emp, month: "2026-10").month
    end
  end

  test "untick all closes the late months; only PD HR / admin may change it" do
    sign_in @emp
    patch reopen_masters_claim_cutoff_rules_path, params: { months: %w[2026-10], open_until: Date.current + 5 }
    assert_nil AppSetting.get(LocalMileagePeriod::OPEN_MONTHS_KEY)
    sign_out @emp
    sign_in user("HR001")
    patch reopen_masters_claim_cutoff_rules_path, params: { months: [ (Date.current - 40).strftime("%Y-%m") ], open_until: Date.current + 5 }
    assert LocalMileagePeriod.reopened_months.any?
    patch reopen_masters_claim_cutoff_rules_path, params: { open_until: "" }
    assert_empty LocalMileagePeriod.reopened_months
  end
end
