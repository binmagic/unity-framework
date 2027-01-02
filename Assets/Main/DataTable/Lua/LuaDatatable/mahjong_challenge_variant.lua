local et = {} 
local data_table = 
 {
 ["index"] = {
["id"] = {1,"number"},
["effective_month"] = {2,"string"},
["rotate_index"] = {3,"number"},
["variant_id"] = {4,"string"},
["display_name"] = {5,"string"},
["shell_pool"] = {6,"array"},
["order_bias"] = {7,"string"},
["opening_pairs_min"] = {8,"number"},
["opening_pairs_max"] = {9,"number"},
["pm_density_min"] = {10,"number"},
["pm_density_max"] = {11,"number"},
["max_zero_match"] = {12,"number"},
["star_pairs"] = {13,"number"},
["wild_pairs"] = {14,"number"},
["category_wild_pairs"] = {15,"number"},
["face_down_pairs"] = {16,"number"},
["allow_hint"] = {17,"bool"},
["allow_shuffle"] = {18,"bool"},
["allow_undo"] = {19,"bool"},
["auto_rescue"] = {20,"bool"},
["shuffle_limit"] = {21,"number"},
["undo_limit"] = {22,"number"},
["hint_limit"] = {23,"number"},
["auto_rescue_limit"] = {24,"number"},
["star_2_ratio"] = {25,"number"},
["star_3_ratio"] = {26,"number"},
["max_shuffle_3star"] = {27,"number"},
["max_undo_3star"] = {28,"number"},
["require_no_restart_3star"] = {29,"bool"},
},
["data"] = { 
	[1]={1,"202701",0,"VA_CLASSIC","经典日",{101,102,103,104},"spread",4,6,0.075,0.095,2,2,1,1,0,true,true,true,true,-1,-1,-1,5,1.55,2.05,0,1,false},
	[2]={2,"202701",1,"VA_PURIST","纯净日",{103,104,105},"top",3,5,0.065,0.085,3,1,0,0,0,false,false,true,false,0,3,0,0,1.6,2.1,0,1,true},
	[3]={3,"202701",2,"VA_COMBO","连击日",{101,102,103,104},"edge",5,7,0.09,0.115,2,3,2,0,0,true,true,true,true,-1,-1,-1,5,1.8,2.25,0,1,false},
	[4]={4,"202701",3,"VA_GRAND","大盘日",{106,107,108},"top",3,5,0.055,0.075,4,2,1,0,2,true,true,true,true,2,3,-1,2,1.5,1.95,1,2,false},
},

}
return data_table