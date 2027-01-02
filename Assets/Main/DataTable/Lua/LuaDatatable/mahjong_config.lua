local et = {} 
local data_table = 
 {
 ["index"] = {
["id"] = {1,"number"},
["key"] = {2,"string"},
["value"] = {3,"number"},
},
["data"] = { 
	[1]={1,"init_coins",500},
	[2]={2,"init_hints",5},
	[3]={3,"init_shuffles",5},
	[4]={4,"match_score_base",240},
	[5]={5,"match_score_combo_step",40},
	[6]={6,"match_score_max",600},
	[7]={7,"tray_capacity",4},
	[8]={8,"match_combo_mult_2",1.5},
	[9]={9,"match_combo_mult_cap",2},
	[10]={10,"match_combo_flat_from",4},
	[11]={11,"star_ratio_1",1.05},
	[12]={12,"star_ratio_2",1.2},
	[13]={13,"star_ratio_3",1.45},
	[14]={14,"gm_mode_switch",0},
	[15]={15,"challenge_seed_version",1},
	[16]={16,"challenge_tz_offset_sec",28800},
	[17]={17,"challenge_refresh_hour",4},
	[18]={18,"challenge_anchor_epoch_day",20819},
	[19]={19,"challenge_candidate_count",24},
	[20]={20,"challenge_backfill_days",31},
	[21]={21,"challenge_trophy_once",1},
	[22]={22,"challenge_time_par_base_sec",15},
	[23]={23,"challenge_time_par_sec_per_pair",3},
	[24]={24,"challenge_time_bonus_per_sec",12},
	[25]={25,"challenge_time_bonus_cap",6000},
},

}
return data_table