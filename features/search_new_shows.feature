@vcr
Feature: Searching for New and Upcoming Shows
  As a user
  I want newly announced and upcoming shows to appear in search suggestions
  So that I can add them to my watchlist

  Scenario: Searching for new show East of Eden
    When I search for "East of Eden"
    Then I should see "East of Eden" in the results

  Scenario: Searching for new show Neuromancer
    When I search for "Neuromancer"
    Then I should see "Neuromancer" in the results
