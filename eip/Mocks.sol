// SPDX-License-Identifier: CC0-1.0
pragma solidity ^0.8.20;
contract Tok { mapping(address=>uint) public balanceOf; mapping(address=>mapping(address=>uint)) public allowance;
 function mint(address a,uint n) external {balanceOf[a]+=n;} function approve(address s,uint n) external returns(bool){allowance[msg.sender][s]=n;return true;}
 function transfer(address t,uint n) external returns(bool){balanceOf[msg.sender]-=n;balanceOf[t]+=n;return true;}
 function transferFrom(address f,address t,uint n) external returns(bool){allowance[f][msg.sender]-=n;balanceOf[f]-=n;balanceOf[t]+=n;return true;} }
contract Policy { mapping(bytes32=>mapping(address=>bool)) public isEligible; function set(bytes32 p,address a,bool b) external {isEligible[p][a]=b;} }
