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
},

}
return data_table